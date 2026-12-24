/**
 * The customer's receipt from its QR (src/public_receipt.js): /r/<id>.<sig>.
 *   - a signed link opens the page and the PDF, with no sign-in;
 *   - a changed id or signature is "not found", so no other receipt can be reached;
 *   - the PDF is the customer's copy (no REPRINT) and carries its own QR;
 *   - the back office's receipt PDF carries the same link.
 */
const assert = require('assert');
const http = require('http');
const express = require('express');
const { publicReceiptRoutes, receiptToken, readToken, officeSig } = require('../src/public_receipt');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

const ID = '1d5f6761-aaaa-bbbb-cccc-1234567890ab';
const OTHER = '9e9e9e9e-aaaa-bbbb-cccc-1234567890ab';
const pool = {
  async query(sql, args = []) {
    if (/FROM epos_orders/.test(sql)) {
      return [[[ID, OTHER].includes(args[0]) ? { id: args[0], email: 'v@x.test', closed_at: '2026-12-10T11:59:00Z', total_minor: 450, tax_minor: 75 } : undefined]];
    }
    if (/FROM epos_order_lines/.test(sql)) return [[{ name: 'Garlic Bread', quantity: 1, unit_price_minor: 450, tax_percentage: 20 }]];
    if (/FROM epos_payments/.test(sql)) return [[{ method: 'card', amount_minor: 450 }]];
    if (/FROM epos_branding/.test(sql)) return [[{ venue_name: 'The Vesopa Kitchen' }]];
    if (/FROM offices/.test(sql)) return [[{ name: 'The Vesopa Kitchen' }]];
    return [[]]; // refund status: none
  },
};

async function main() {
  console.log('Public receipt (QR)\n');
  const token = receiptToken(ID, 's');
  assert.strictEqual(readToken(token, 's'), ID);
  assert.strictEqual(readToken(token, 'other-secret'), null);
  assert.strictEqual(readToken(`${OTHER}.${token.split('.')[1]}`, 's'), null, 'another receipt with this signature');
  assert.strictEqual(readToken(`${token.slice(0, -1)}${token.endsWith('A') ? 'B' : 'A'}`, 's'), null, 'a changed signature');
  assert.strictEqual(readToken('../../etc', 's'), null);
  ok('the link is signed: change a character and it reaches nothing');

  const web = express();
  web.use(publicReceiptRoutes({ pool, secret: 's' }));
  const srv = await new Promise((r) => { const s = web.listen(0, '127.0.0.1', () => r(s)); });
  const get = (p) => new Promise((resolve, reject) => {
    http.get({ host: '127.0.0.1', port: srv.address().port, path: p }, (res) => {
      const chunks = []; res.on('data', (c) => chunks.push(c)); res.on('end', () => resolve({ code: res.statusCode, type: res.headers['content-type'], robots: res.headers['x-robots-tag'], body: Buffer.concat(chunks) }));
    }).on('error', reject);
  });

  const page = await get(`/r/${token}`);
  assert.strictEqual(page.code, 200);
  assert.ok(/text\/html/.test(page.type) && page.robots === 'noindex, nofollow');
  const html = page.body.toString();
  assert.ok(html.includes('The Vesopa Kitchen') && html.includes('Receipt 1D5F6761') && html.includes(`/r/${token}.pdf`) && html.includes('Download PDF') && html.includes('Share'));
  ok('the receipt page opens with no sign-in: the venue, the receipt drawn, Download and Share');

  const pdf = await get(`/r/${token}.pdf`);
  assert.strictEqual(pdf.code, 200);
  assert.strictEqual(pdf.type, 'application/pdf');
  assert.ok(pdf.body.slice(0, 5).toString() === '%PDF-');
  ok('the PDF itself, inline');

  for (const bad of [`/r/${OTHER}.${token.split('.')[1]}`, `/r/${token}x`, '/r/nothing', `/r/${OTHER}.${token.split('.')[1]}.pdf`]) {
    assert.strictEqual((await get(bad)).code, 404, bad);
  }
  ok('anything else is "not found"');

  // A till signs with its venue's key (GET /api/device/terminal hands it over).
  const tillToken = `${ID}.${officeSig(ID, 'V@x.test', 's')}`;
  assert.strictEqual((await get(`/r/${tillToken}`)).code, 200);
  assert.strictEqual((await get(`/r/${tillToken}.pdf`)).code, 200);
  assert.strictEqual((await get(`/r/${ID}.${officeSig(ID, 'other@venue.test', 's')}`)).code, 404, 'another venue\'s key');
  ok('a link printed by the venue\'s own till opens; one signed with another venue\'s key does not');

  srv.close();
  const fs = require('fs');
  const bo = fs.readFileSync(require.resolve('../src/backoffice.js'), 'utf8');
  assert.ok(/receiptUrl: require\('\.\/public_receipt'\)\.receiptUrl\(req, r\.order\.id, secret\)/.test(bo));
  ok('the back office\'s receipt PDF carries the customer\'s link');

  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
