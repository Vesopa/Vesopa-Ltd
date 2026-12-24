/**
 * The receipt PDF is the Vesopa EPOS till's own receipt (owner, 2026-12-10:
 * "Exact receipt from the Vesopa EPOS"), drawn on the server from the venue's
 * receipt design, as vesopa_epos/lib/ui/receipt_pdf.dart draws it on the till.
 *
 *   - the till's sections, in the venue's design: header, address, VAT No,
 *     Served by, modifiers, unit prices, notes, TOTAL, tenders, VAT ANALYSIS,
 *     points, footer, the receipt number, Co. No, Powered by;
 *   - 80mm and 58mm rolls;
 *   - a back office copy says REPRINT, a refunded bill says so, a customer's
 *     own copy (QR pay, e-mail) does not say REPRINT;
 *   - the barcode is Code 128 of the receipt number (checked by a decoder
 *     when it was written; frozen here);
 *   - a venue with no design gets the till's defaults;
 *   - the back office draws the PDF inline with the vendored pdf.js.
 */
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const zlib = require('zlib');
const { receiptPdf, loadBranding, code128, receiptNumber } = require('../src/receipt_pdf');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

/** The text a PDF from pdfkit shows: every TJ array's hex strings, inflated and joined. */
function pdfText(buf) {
  const raw = buf.toString('latin1');
  let out = '';
  const re = /stream\r?\n/g;
  let m;
  while ((m = re.exec(raw))) {
    const start = m.index + m[0].length;
    const end = raw.indexOf('endstream', start);
    let body = Buffer.from(raw.slice(start, end), 'latin1');
    try { body = zlib.inflateSync(body); } catch { continue; }
    const s = body.toString('latin1');
    for (const arr of s.matchAll(/\[([^\]]*)\]\s*TJ/g)) {
      const pieces = [...arr[1].matchAll(/<([0-9a-fA-F]*)>/g)].map((h) => Buffer.from(h[1], 'hex').toString('latin1'));
      out += `${pieces.join('')}\n`;
    }
  }
  return out;
}
const pageWidthMm = (buf) => {
  const m = /\/MediaBox \[0 0 ([\d.]+) ([\d.]+)\]/.exec(buf.toString('latin1'));
  return Math.round((Number(m[1]) / 72) * 25.4);
};

const order = {
  id: '1d5f6761-aaaa-bbbb-cccc-1234567890ab', closed_at: '2026-12-10T11:59:00Z', table_number: 1, covers: 2,
  clerk_name: 'Muzahid Islam', total_minor: 1985, tax_minor: 331, discount_minor: 0, points_earned: 19, points_balance: 240,
};
const lines = [
  { name: 'Hooker', quantity: 1, unit_price_minor: 1095, tax_percentage: 20, is_modifier: 0 },
  { name: 'Beans', quantity: 1, unit_price_minor: 0, tax_percentage: 20, is_modifier: 1 },
  { name: 'Kids Sausages', quantity: 1, unit_price_minor: 500, tax_percentage: 20, is_modifier: 0, note: 'No ketchup' },
  { name: 'Blackcurrant Fruit Shoot', quantity: 2, unit_price_minor: 100, tax_percentage: 0, is_modifier: 0 },
  { name: 'Pint Coke Zero', quantity: 1, unit_price_minor: 290, tax_percentage: 20, is_modifier: 0 },
];
const payments = [{ method: 'card', amount_minor: 1985, reference: 'pi_123' }];
const branding = {
  venue_name: 'Pontardawe RFC', address_line1: 'The Clubhouse', city: 'Pontardawe', postcode: 'SA8 4EG',
  phone: '01792 862000', vat_number: 'GB123456789', header_note: 'Up the Swans', footer_message: 'Diolch yn fawr',
  footer_note: 'Open every day', company_number: '01234567', show_qr: 1, qr_url: 'https://pontardawerfc.com',
};

async function main() {
  console.log('Receipt PDF: the till\'s own receipt\n');

  const buf = await receiptPdf({ order, lines, payments, status: { status: 'paid', refunds: [] } }, 'The Vesopa Kitchen', { branding, reprint: true });
  const text = pdfText(buf);
  for (const want of ['PONTARDAWE RFC', 'The Clubhouse', 'Pontardawe SA8 4EG', 'Tel 01792 862000', 'VAT No GB123456789', 'Up the Swans',
    '*** REPRINT ***', 'Date', 'Thu 10 Dec 2026', 'Time', '11:59', 'Table', 'Covers', 'Served by', 'Muzahid Islam',
    'Hooker', '+ Beans', '* No ketchup', 'Blackcurrant Fruit Shoot', '@ £1.00 each', 'TOTAL', '£19.85', 'Card (Dojo)',
    'VAT ANALYSIS', '20%', 'Points earned', 'Points balance', 'Diolch yn fawr', 'Open every day', 'Receipt 1D5F6761',
    'Co. No 01234567', 'Powered by VESOPA EPOS']) {
    assert.ok(text.includes(want), `missing "${want}" in:\n${text}`);
  }
  assert.ok(!text.includes('REFUNDED'), 'a paid bill does not say refunded');
  // A free modifier carries no "£0.00".
  assert.ok(!text.includes('£0.00'), 'a free modifier printed £0.00');
  assert.strictEqual(pageWidthMm(buf), 80);
  ok('the till\'s sections, in the venue\'s own design, on an 80mm roll');

  const withQr = pdfText(await receiptPdf({ order, lines, payments }, 'X', { branding, receiptUrl: 'https://bo.test/r/abc.def' }));
  assert.ok(withQr.includes('Scan for your receipt') && withQr.includes('pontardawerfc.com'), withQr);
  assert.ok(!text.includes('Scan for your receipt'), 'no receipt QR without its address');
  ok('the customer\'s receipt QR, "Scan for your receipt", and the venue\'s own QR labelled with its site');

  const narrow = await receiptPdf({ order, lines, payments }, 'The Vesopa Kitchen', { branding: { ...branding, paper_width_mm: 58 } });
  assert.strictEqual(pageWidthMm(narrow), 58);
  assert.ok(pdfText(narrow).includes('PONTARDAWE RFC'));
  ok('a 58mm roll when the venue prints on 58mm');

  const refunded = pdfText(await receiptPdf({
    order, lines, payments,
    status: { status: 'refunded', refunds: [{ at: '2026-12-10T12:02:00Z', amount_minor: 1985, staff_name: 'Muzahid Islam', reason: 'Item returned' }] },
  }, 'X', { branding }));
  assert.ok(refunded.includes('*** REFUNDED ***') && refunded.includes('-£19.85') && refunded.includes('M. Islam · Item returned') && refunded.includes('Refund 12:02'), refunded);
  const part = pdfText(await receiptPdf({ order, lines, payments, status: { status: 'part_refunded', refunds: [{ at: '2026-12-10T12:02:00Z', amount_minor: 500 }] } }, 'X', { branding }));
  assert.ok(part.includes('*** PART REFUNDED ***') && part.includes('-£5.00'));
  ok('a refunded or part-refunded bill says so, each refund short: the time, the amount, M. Islam · reason');

  const own = pdfText(await receiptPdf({ order, lines, payments }, 'X', { branding, reprint: false }));
  assert.ok(!own.includes('REPRINT'), 'a customer\'s own copy is not a reprint');
  ok('a customer\'s own copy (QR pay, e-mail) is not marked REPRINT');

  const plain = pdfText(await receiptPdf({ order: { ...order, clerk_name: null }, lines, payments }, 'The Vesopa Kitchen'));
  for (const want of ['THE VESOPA KITCHEN', 'Thank you for your custom', 'VAT ANALYSIS', 'Receipt 1D5F6761', 'Powered by VESOPA EPOS']) {
    assert.ok(plain.includes(want), `missing default "${want}"`);
  }
  ok('a venue with no design gets the till\'s defaults');

  const deal = pdfText(await receiptPdf({
    order: { ...order, discount_minor: 200, voucher_minor: 100, voucher_code: 'SAVE1', service_minor: 150, total_minor: 1835, training: 1 },
    lines, payments: [{ method: 'cash', amount_minor: 2000, cash_breakdown: '2000x1' }],
  }, 'X', { branding: { ...branding, show_vat_breakdown: 0, show_served_by: 0 } }));
  for (const want of ['Subtotal', '£19.85', 'Discount', '-£2.00', 'Voucher SAVE1', '-£1.00', 'Service', '£1.50', 'Cash', '1 x £20', 'Change', '£1.65', 'VAT included', 'TRAINING - NOT A VALID RECEIPT']) {
    assert.ok(deal.includes(want), `missing "${want}" in:\n${deal}`);
  }
  assert.ok(!deal.includes('Served by') && !deal.includes('VAT ANALYSIS'), 'switched-off sections still printed');
  ok('discounts, vouchers, service, cash counted in, change and training, as the till prints them');

  // Code 128 set B of the receipt number, start B (104) to stop; read back by a
  // barcode decoder (zxing) as "1D5F6761" when this was written.
  assert.strictEqual(receiptNumber(order.id), '1D5F6761');
  assert.strictEqual(code128('1D5F6761').join(''), '2112141232211123132132121323112231123121312231121232212211322331112');
  ok('the barcode is Code 128 of the receipt number');

  const fallback = await loadBranding({ query: async () => { throw new Error('no table'); } }, 'v@x.test');
  assert.strictEqual(fallback.footer_message, 'Thank you for your custom');
  const saved = await loadBranding({ query: async () => [[{ venue_name: 'Saved' }]] }, 'v@x.test');
  assert.strictEqual(saved.venue_name, 'Saved');
  assert.strictEqual(saved.show_barcode, 1);
  ok('the venue\'s design is read with the defaults filled in, and never stops the receipt');

  const PUBLIC = path.join(__dirname, '..', 'public');
  for (const f of ['pdf.min.mjs', 'pdf.worker.min.mjs', 'LICENSE', 'standard_fonts/LiberationSans-Regular.ttf', 'standard_fonts/LiberationSans-Bold.ttf', 'standard_fonts/LICENSE_LIBERATION']) {
    assert.ok(fs.existsSync(path.join(PUBLIC, 'vendor/pdfjs', f)), `vendor/pdfjs/${f} missing`);
  }
  const app = fs.readFileSync(path.join(PUBLIC, 'app.js'), 'utf8');
  assert.ok(/async function drawReceiptPdf/.test(app) && /\/vendor\/pdfjs\/pdf\.min\.mjs\?v=/.test(app) && /standardFontDataUrl: '\/vendor\/pdfjs\/standard_fonts\/'/.test(app));
  ok('the back office draws the receipt inline with its own copy of pdf.js');

  console.log(`\n${passed} checks passed`);
}

main().catch((e) => { console.error(e); process.exit(1); });
