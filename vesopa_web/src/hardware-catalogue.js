'use strict';

/**
 * The hardware Vesopa sells: the home page teaser, /hardware, each product's
 * own page (/hardware/<slug>), the hardware checkout, the Google Merchant feed
 * and /llms.txt.
 *
 * The products themselves are in hardware-products.json (owner, 2026-11-30:
 * the final list, Shenzhen Carav Electronics), so the PDF brochure is built
 * from the same data (tool/make_hardware_brochure.py). Photos: the main one
 * (public/assets/v2/<hero>.jpg, small copy in sm/) has a Vesopa screen on the
 * device; the rest are the supplier's, in public/assets/v2/hw/<sku>-N.webp
 * (N = 1 is the main photo again, square).
 *
 * Prices are Vesopa's retail prices, ex VAT; supplier cost prices are never
 * here. `stock: 'in'` = in the UK, delivered free; anything else would ship
 * from the supplier and the customer picks one of DELIVERY.
 *
 * Products from the earlier supplier (OCOM, 2026-10-24) are in `RETIRED`: their
 * old addresses 301 to the product that replaced them.
 */
const DATA = require('./hardware-products.json');

const IMG = '/assets/v2/';
const HW = '/assets/v2/hw/';
/* Bumped whenever tool/make_hardware_photos.py redraws the photos, so Google
 * Merchant and browsers fetch the new pictures at the same addresses. */
const PHOTO_V = '?v=20261201';
const gallery = (sku, n) => Array.from({ length: Math.max(0, n - 1) }, (_, i) => `${HW}${sku.toLowerCase()}-${i + 2}.webp${PHOTO_V}`);

const PRODUCTS = DATA.products.map((p) => ({
  ...p,
  img: `${IMG}${p.hero}.jpg${PHOTO_V}`,
  gallery: gallery(p.sku, p.photos),
}));

/** Old SKU or slug (earlier supplier) to the slug of the product that replaced it. */
const RETIRED = DATA.retired;
const SUPPLIER = DATA.supplier;

const CATEGORIES = [
  ['all', 'All hardware'], ['till', 'Tills'], ['kitchen', 'Kitchen screens'],
  ['printer', 'Printers'], ['scanner', 'Scanners'], ['kiosk', 'Kiosks'],
];

/**
 * Delivery for anything not already in the UK, ex VAT. The owner's figures are
 * in dollars (DHL $300 for about 3 days, $120 for about 15 days); these are
 * their sterling equivalents.
 */
const DELIVERY = {
  express: { key: 'express', name: 'DHL Express, about 3 working days', minor: 23000 },
  standard: { key: 'standard', name: 'Standard, about 15 working days', minor: 9500 },
};
const VAT_RATE = 0.2;

const gbp = (n) => '£' + Number(n).toLocaleString('en-GB', { maximumFractionDigits: 2 });

/** The small WebP made for cards (public/assets/v2/sm/); the full image stays for zoom. */
const small = (src) => (src ? src.replace(/\/assets\/v2\/([^/]+)\.jpg(\?[^/]*)?$/, '/assets/v2/sm/$1.webp$2') : src);

const bySku = (sku) => PRODUCTS.find((p) => p.sku === sku) || null;
const bySlug = (slug) => PRODUCTS.find((p) => p.slug === slug) || null;

/** "POS-1566:2,OCPP-80A:1" (or an object) to [{ sku, qty }], unknown SKUs dropped, 1-50 each. */
function parseCart(raw) {
  const pairs = typeof raw === 'string'
    ? raw.split(',').map((s) => s.split(':'))
    : Object.entries(raw || {});
  const out = new Map();
  for (const [sku, q] of pairs) {
    const p = bySku(String(sku || '').trim());
    const qty = Math.max(0, Math.min(50, parseInt(q, 10) || 0));
    if (p && qty) out.set(p.sku, (out.get(p.sku) || 0) + qty);
  }
  return [...out].map(([sku, qty]) => ({ sku, qty: Math.min(50, qty) }));
}

const cartString = (cart) => cart.map((l) => `${l.sku}:${l.qty}`).join(',');

/**
 * The priced order, always from the catalogue (never from the browser): lines,
 * subtotal, delivery, VAT and total, in pence. `delivery` is required (express
 * or standard) only when something is not in stock.
 */
function priceCart(cart, deliveryKey) {
  const lines = cart.map((l) => {
    const p = bySku(l.sku);
    return { sku: p.sku, name: p.name, qty: l.qty, unit_minor: p.price * 100, total_minor: p.price * 100 * l.qty, stock: p.stock };
  });
  const needsDelivery = lines.some((l) => l.stock !== 'in');
  const delivery = needsDelivery ? DELIVERY[deliveryKey] || null : null;
  const goods = lines.reduce((t, l) => t + l.total_minor, 0);
  const deliveryMinor = delivery ? delivery.minor : 0;
  const subtotal = goods + deliveryMinor;
  const vat = Math.round(subtotal * VAT_RATE);
  return { lines, needsDelivery, delivery, goods, deliveryMinor, subtotal, vat, total: subtotal + vat };
}

/** Frequently bought together for one product, or for a whole cart (minus what is in it). */
function goesWith(skus, limit = 3) {
  const have = new Set(skus);
  const seen = new Set();
  const out = [];
  for (const sku of skus) {
    for (const g of (bySku(sku) || {}).goes || []) {
      if (!have.has(g) && !seen.has(g)) { seen.add(g); out.push(bySku(g)); }
    }
  }
  return out.filter(Boolean).slice(0, limit);
}

/** A product's weight from its specs ("3.5 kg", "..., 249 g"), as schema.org has it; null if unknown. */
function weightOf(p) {
  const row = (p.specs || []).find(([k]) => /weight/i.test(k));
  const m = row && String(row[1]).match(/([0-9]+(?:\.[0-9]+)?)\s*(kg|g)\b/i);
  if (!m) return null;
  return { '@type': 'QuantitativeValue', value: Number(m[1]), unitCode: m[2].toLowerCase() === 'kg' ? 'KGM' : 'GRM' };
}

/*
 * THE PRODUCT AS GOOGLE READS IT (owner, 2026-11-19: Search Console's
 * merchant listings missing shippingDetails and hasMerchantReturnPolicy, and
 * Merchant Center's "Missing shipping weight"). Delivery as the checkout
 * charges it (priceCart): free in the UK for what is already here, else
 * DELIVERY's standard and express, VAT included as the price is. Returns as
 * /refund says: unused hardware within 14 days of delivery. The shipping
 * cost on each offer is the product's own, so Merchant Center needs no
 * weight-based rate for it; the weight is given where the supplier states it.
 * No rating or review is written until real customers have left some: a
 * made-up one is against Google's rules.
 */
function productLd(p, site) {
  const day = (min, max) => ({ '@type': 'QuantitativeValue', minValue: min, maxValue: max, unitCode: 'DAY' });
  const weight = weightOf(p);
  const ship = (minor, handling, transit) => ({
    '@type': 'OfferShippingDetails',
    shippingRate: { '@type': 'MonetaryAmount', value: Number(((minor * (1 + VAT_RATE)) / 100).toFixed(2)), currency: 'GBP' },
    shippingDestination: { '@type': 'DefinedRegion', addressCountry: 'GB' },
    deliveryTime: { '@type': 'ShippingDeliveryTime', handlingTime: day(...handling), transitTime: day(...transit) },
    ...(weight ? { weight } : {}),
  });
  const shippingDetails = p.stock === 'in'
    ? [ship(0, [0, 1], [1, 3])]
    : [ship(DELIVERY.standard.minor, [1, 3], [10, 15]), ship(DELIVERY.express.minor, [1, 3], [2, 4])];
  const photos = [p.img, ...(p.gallery || [])].filter((v, i, a) => v && a.indexOf(v) === i);
  return {
    '@context': 'https://schema.org',
    '@type': 'Product',
    name: p.name,
    sku: p.sku,
    mpn: p.sku,
    image: photos.map((s) => site + s),
    description: p.headline,
    brand: { '@type': 'Brand', name: 'Vesopa' },
    ...(weight ? { weight } : {}),
    offers: {
      '@type': 'Offer',
      priceCurrency: 'GBP',
      price: (p.price * (1 + VAT_RATE)).toFixed(2),
      itemCondition: 'https://schema.org/NewCondition',
      availability: 'https://schema.org/' + (p.stock === 'in' ? 'InStock' : 'PreOrder'),
      url: `${site}/hardware/${p.slug}`,
      seller: { '@type': 'Organization', name: 'Vesopa Software Ltd' },
      shippingDetails,
      hasMerchantReturnPolicy: {
        '@type': 'MerchantReturnPolicy',
        applicableCountry: 'GB',
        returnPolicyCategory: 'https://schema.org/MerchantReturnFiniteReturnWindow',
        merchantReturnDays: 14,
        returnMethod: 'https://schema.org/ReturnByMail',
        // /refund: unused hardware back within 14 days, the customer pays the postage back
        // (Search Console, 2026-12-01: "Missing field returnFees").
        returnFees: 'https://schema.org/ReturnFeesCustomerResponsibility',
        refundType: 'https://schema.org/FullRefund',
        merchantReturnLink: `${site}/refund`,
      },
    },
  };
}

const CATEGORY_NAME = Object.fromEntries(CATEGORIES);
const xml = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/** The product in plain words: the headline, the highlights and the specs. */
function describe(p) {
  return [p.headline, ...(p.highlights || []).map((h) => h + '.'),
    ...(p.features || []).map((f) => `${f.title}: ${f.text}`), `Runs ${p.runs}.`, p.photoNote || '']
    .filter(Boolean).join(' ');
}

/*
 * THE GOOGLE MERCHANT CENTER FEED (owner, 2026-11-30): /merchant-feed.xml,
 * RSS 2.0 with Google's g: fields, added once in Merchant Center as a
 * scheduled fetch so the listings follow this file. Prices include VAT (UK
 * listings must). Brand Vesopa with the model number as the MPN: there is no
 * GTIN, these are own-brand. Delivery as productLd has it.
 */
function merchantFeed(site) {
  const items = PRODUCTS.map((p) => {
    const photos = [p.img, ...(p.gallery || [])];
    const weight = weightOf(p);
    const inUk = p.stock === 'in';
    const ship = inUk
      ? [['0.00', 0, 1, 1, 3]]
      : [[((DELIVERY.standard.minor * (1 + VAT_RATE)) / 100).toFixed(2), 1, 3, 10, 15], [((DELIVERY.express.minor * (1 + VAT_RATE)) / 100).toFixed(2), 1, 3, 2, 4]];
    const lines = [
      `<g:id>${xml(p.sku)}</g:id>`,
      `<g:title>${xml(p.name)}</g:title>`,
      `<g:description>${xml(describe(p))}</g:description>`,
      `<g:link>${xml(`${site}/hardware/${p.slug}`)}</g:link>`,
      `<g:image_link>${xml(site + photos[0])}</g:image_link>`,
      ...photos.slice(1, 11).map((s) => `<g:additional_image_link>${xml(site + s)}</g:additional_image_link>`),
      `<g:availability>${inUk ? 'in_stock' : 'preorder'}</g:availability>`,
      `<g:price>${(p.price * (1 + VAT_RATE)).toFixed(2)} GBP</g:price>`,
      `<g:condition>new</g:condition>`,
      `<g:brand>Vesopa</g:brand>`,
      `<g:mpn>${xml(p.sku)}</g:mpn>`,
      `<g:product_type>${xml(`Hardware > ${CATEGORY_NAME[p.cat] || p.cat}`)}</g:product_type>`,
      `<g:is_bundle>no</g:is_bundle>`,
      ...(weight ? [`<g:shipping_weight>${weight.value} ${weight.unitCode === 'KGM' ? 'kg' : 'g'}</g:shipping_weight>`] : []),
      ...ship.map(([price, hMin, hMax, tMin, tMax]) =>
        `<g:shipping><g:country>GB</g:country><g:price>${price} GBP</g:price><g:min_handling_time>${hMin}</g:min_handling_time><g:max_handling_time>${hMax}</g:max_handling_time><g:min_transit_time>${tMin}</g:min_transit_time><g:max_transit_time>${tMax}</g:max_transit_time></g:shipping>`),
      ...(p.specs || []).filter(([k]) => !/warranty/i.test(k)).slice(0, 12).map(([k, v]) =>
        `<g:product_detail><g:section_name>Specification</g:section_name><g:attribute_name>${xml(k)}</g:attribute_name><g:attribute_value>${xml(v)}</g:attribute_value></g:product_detail>`),
      ...(p.features || []).map((f) =>
        `<g:product_detail><g:section_name>Features</g:section_name><g:attribute_name>${xml(f.title)}</g:attribute_name><g:attribute_value>${xml(f.text)}</g:attribute_value></g:product_detail>`),
      ...(p.highlights || []).slice(0, 10).map((h) => `<g:product_highlight>${xml(h)}</g:product_highlight>`),
    ];
    return `  <item>\n    ${lines.join('\n    ')}\n  </item>`;
  });
  return `<?xml version="1.0" encoding="UTF-8"?>\n<rss version="2.0" xmlns:g="http://base.google.com/ns/1.0">\n<channel>\n` +
    `  <title>Vesopa EPOS Hardware</title>\n  <link>${xml(site)}/hardware</link>\n` +
    `  <description>Tills, kitchen screens, printers, scanners and kiosks from Vesopa Software Ltd, UK.</description>\n` +
    `${items.join('\n')}\n</channel>\n</rss>\n`;
}

module.exports = {
  productLd, weightOf, merchantFeed, describe, RETIRED, SUPPLIER,
  small, PRODUCTS, CATEGORIES, DELIVERY, VAT_RATE, gbp, bySku, bySlug, parseCart, cartString, priceCart, goesWith,
  TEASER: ['WING', 'KDS-2150', 'CP-80303', 'BS-A727', 'AIO-1521', 'CP-80310'],
};
