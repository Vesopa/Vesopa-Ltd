/**
 * A day's takings as a Xero invoice (src/xero_summary.js), no database:
 *   - lines by account code x VAT, product code before sub department before
 *     department before the default;
 *   - the bill's discount shared across its lines, as the Z report does;
 *   - service charge and gratuity lines; a voucher with no voucher payment is
 *     a negative line, one tendered as a payment is not counted twice;
 *   - refunds at the refunded lines' VAT, off the tenders the bill was paid by;
 *   - payments by method, the difference line, held over 5p;
 *   - a day below zero is a credit note; unmapped things are named.
 */
'use strict';

const assert = require('assert');
const s = require('../src/xero_summary');

let passed = 0;
const ok = (name) => { passed++; console.log(`  ok  ${name}`); };

const MAP = {
  sales_default: '200', service: '210', gratuity: '211', voucher: '220', rounding: '260',
  tender: { cash: '090', card: '091', giftcard: '815', voucher: '820' },
  tax: { '20': 'OUTPUT2', '5': 'RROUTPUT', '0': 'ZERORATEDOUTPUT' },
  no_vat_tax: 'NONE',
};

const line = (o) => ({ order_id: 'A', line_no: 0, quantity: 1, unit_price_minor: 0, tax_percentage: 20, discount_minor: 0, order_discount_minor: 0, product_code: null, group_code: null, department_code: null, ...o });
const order = (o) => ({ id: 'A', total_minor: 0, service_minor: 0, gratuity_minor: 0, voucher_minor: 0, points_value_minor: 0, deposit_minor: 0, ...o });
const byDesc = (built, d) => built.lines.filter((l) => l.Description === d);

// 1. account codes and VAT grouping
{
  const data = {
    orders: [order({ id: 'A' })],
    lines: [
      line({ unit_price_minor: 1000, product_code: '201', group_code: '202', department_code: '203' }),
      line({ line_no: 1, unit_price_minor: 500, group_code: '202', department_code: '203' }),
      line({ line_no: 2, unit_price_minor: 300, department_code: '203' }),
      line({ line_no: 3, unit_price_minor: 250, tax_percentage: 0 }),
      line({ line_no: 4, unit_price_minor: 400, tax_percentage: 5 }),
    ],
    payments: [{ order_id: 'A', method: 'Card', amount_minor: 2450 }],
    refunds: [],
  };
  const b = s.buildDay(data, MAP);
  const codes = Object.fromEntries(b.lines.map((l) => [`${l.AccountCode}|${l.TaxType}`, l.UnitAmount]));
  assert.deepStrictEqual(codes, { '201|OUTPUT2': 10, '202|OUTPUT2': 5, '203|OUTPUT2': 3, '200|ZERORATEDOUTPUT': 2.5, '200|RROUTPUT': 4 });
  assert.strictEqual(b.type, 'ACCREC');
  assert.deepStrictEqual(b.payments, [{ method: 'card', account: '091', amount: 24.5 }]);
  assert.strictEqual(b.totals.difference_minor, 0);
  assert.strictEqual(b.held, false);
  assert.deepStrictEqual(b.problems, []);
  ok('product, sub department, department, default account; one line per code and VAT');
}

// 2. bill discount shared, service and gratuity, voucher reduction
{
  const data = {
    orders: [order({ id: 'A', service_minor: 150, gratuity_minor: 200, voucher_minor: 300 })],
    lines: [
      line({ unit_price_minor: 1000, order_discount_minor: 100 }),
      line({ line_no: 1, unit_price_minor: 1000, order_discount_minor: 100, tax_percentage: 0 }),
    ],
    // 2000 - 100 discount + 150 service + 200 tip - 300 voucher = 1950
    payments: [{ order_id: 'A', method: 'cash', amount_minor: 1950 }],
    refunds: [],
  };
  const b = s.buildDay(data, MAP);
  assert.strictEqual(byDesc(b, 'Sales (VAT 20%)')[0].UnitAmount, 9.5);
  assert.strictEqual(byDesc(b, 'Sales (no VAT)')[0].UnitAmount, 9.5);
  assert.deepStrictEqual(byDesc(b, 'Service charge')[0], { Description: 'Service charge', Quantity: 1, UnitAmount: 1.5, AccountCode: '210', TaxType: 'NONE' });
  assert.strictEqual(byDesc(b, 'Gratuities')[0].AccountCode, '211');
  assert.strictEqual(byDesc(b, 'Vouchers')[0].UnitAmount, -3);
  assert.strictEqual(b.totals.difference_minor, 0);
  ok('bill discount shared by worth; service, gratuity, voucher lines; balances');
}

// 3. voucher tendered as a payment is not also a reduction
{
  const data = {
    orders: [order({ id: 'A', voucher_minor: 300 })],
    lines: [line({ unit_price_minor: 1000 })],
    payments: [{ order_id: 'A', method: 'Voucher', amount_minor: 300 }, { order_id: 'A', method: 'Cash', amount_minor: 700 }],
    refunds: [],
  };
  const b = s.buildDay(data, MAP);
  assert.strictEqual(byDesc(b, 'Vouchers').length, 0);
  assert.deepStrictEqual(b.payments.map((p) => [p.method, p.account, p.amount]), [['voucher', '820', 3], ['cash', '090', 7]]);
  assert.strictEqual(b.totals.difference_minor, 0);
  ok('a voucher paid as a tender is counted once');
}

// 4. refund of an earlier day's line, split over that bill's tenders
{
  const data = {
    orders: [order({ id: 'T' })],
    lines: [line({ order_id: 'T', unit_price_minor: 2000 })],
    payments: [{ order_id: 'T', method: 'card', amount_minor: 2000 }],
    refunds: [{ id: 'r1', order_id: 'OLD', amount_minor: 600, line_nos: '1' }],
    refundLines: [
      line({ order_id: 'OLD', line_no: 0, unit_price_minor: 1000 }),
      line({ order_id: 'OLD', line_no: 1, unit_price_minor: 600, tax_percentage: 5, product_code: '205' }),
    ],
    refundPayments: [{ order_id: 'OLD', method: 'cash', amount_minor: 800 }, { order_id: 'OLD', method: 'card', amount_minor: 800 }],
  };
  const b = s.buildDay(data, MAP);
  const refundLine = b.lines.find((l) => l.AccountCode === '205');
  assert.deepStrictEqual([refundLine.UnitAmount, refundLine.TaxType], [-6, 'RROUTPUT']);
  const pay = Object.fromEntries(b.payments.map((p) => [p.method, p.amount]));
  assert.deepStrictEqual(pay, { card: 17, cash: -3 });
  assert.strictEqual(b.totals.refunds_minor, 600);
  assert.strictEqual(b.held, true, 'a tender below zero waits for a person');
  ok('refund at the refunded line\'s account and VAT, off the bill\'s tenders');
}

// 5. a difference over 5p holds the day; pennies do not
{
  const mk = (paid) => s.buildDay({
    orders: [order({})], lines: [line({ unit_price_minor: 1000 })],
    payments: [{ order_id: 'A', method: 'cash', amount_minor: paid }], refunds: [],
  }, MAP);
  const small = mk(1002);
  assert.strictEqual(small.held, false);
  const diff = byDesc(small, 'Difference (EPOS rounding)')[0];
  assert.deepStrictEqual([diff.UnitAmount, diff.AccountCode], [0.02, '260']);
  const big = mk(1500);
  assert.strictEqual(big.held, true);
  assert.ok(big.problems[0].includes('5.00'));
  ok('difference line to rounding; over 5p the day is held');
}

// 6. a day of refunds only is a credit note; unmapped things are named
{
  const b = s.buildDay({
    orders: [], lines: [], payments: [],
    refunds: [{ id: 'r', order_id: 'X', amount_minor: 500, line_nos: '' }],
    refundLines: [line({ order_id: 'X', unit_price_minor: 500 })],
    refundPayments: [{ order_id: 'X', method: 'amex', amount_minor: 500 }],
  }, MAP);
  assert.strictEqual(b.type, 'ACCRECCREDIT');
  assert.strictEqual(b.lines[0].UnitAmount, 5);
  assert.deepStrictEqual(b.payments, [{ method: 'amex', account: null, amount: 5 }]);
  assert.ok(b.problems.some((p) => /payments by amex/.test(p)));
  const none = s.buildDay({ orders: [order({})], lines: [line({ unit_price_minor: 100, tax_percentage: 12.5 })], payments: [{ order_id: 'A', method: 'cash', amount_minor: 100 }], refunds: [] }, { tender: { cash: '090' } });
  assert.ok(none.problems.some((p) => /default sales account/.test(p)));
  assert.ok(none.problems.some((p) => /VAT 12.5%/.test(p)));
  ok('refunds-only day is a credit note; missing account, tender and VAT named');
}

// 7. empty day; document body; trading window and dates
{
  assert.strictEqual(s.buildDay({ orders: [], lines: [], payments: [], refunds: [] }, MAP).empty, true);
  const b = s.buildDay({ orders: [order({})], lines: [line({ unit_price_minor: 100 })], payments: [{ order_id: 'A', method: 'cash', amount_minor: 100 }], refunds: [] }, MAP);
  const doc = s.xeroDocument(b, { day: '2026-12-14', reference: 'VESOPA-2026-12-14', contactId: 'c1', invoiceId: 'i1' });
  assert.deepStrictEqual([doc.Type, doc.InvoiceNumber, doc.InvoiceID, doc.LineAmountTypes, doc.Contact.ContactID, doc.Status], ['ACCREC', 'VESOPA-2026-12-14', 'i1', 'Inclusive', 'c1', 'AUTHORISED']);
  const w = s.dayWindow('2026-12-14', 4);
  assert.deepStrictEqual([w.from.getDate(), w.from.getHours(), w.to.getDate(), w.to.getHours(), w.to.getMinutes()], [14, 4, 15, 3, 59]);
  assert.strictEqual(s.dayBefore('2026-03-01'), '2026-02-28');
  assert.strictEqual(s.dayBefore('2026-01-01', 2), '2025-12-30');
  assert.strictEqual(s.methodKey('Gift Card'), 'gift_card');
  assert.strictEqual(s.rateKey(20.0), '20');
  ok('empty day, invoice body, trading window from 04:00, day arithmetic');
}

// 8. the bill discount's pennies go to the largest lines
{
  const m = s.lineMoney([
    line({ unit_price_minor: 100, order_discount_minor: 10 }),
    line({ line_no: 1, unit_price_minor: 200, order_discount_minor: 10 }),
  ]);
  assert.deepStrictEqual(m, [97, 193]);
  ok('bill discount pennies to the largest line');
}

console.log(`\n${passed} checks passed`);
