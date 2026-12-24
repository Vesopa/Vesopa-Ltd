/**
 * One trading day of a venue (or one site of it) as a Xero sales invoice and
 * its payments (owner, 2026-12-15: "connect Xero to Vesopa EPOS"; daily
 * summary, sent nightly).
 *
 *   * Sales side: every line's money after its own discount and its share of
 *     the bill's discount (as financialSummary() in reports.js does, so Xero
 *     agrees with the Z report), grouped by account code x VAT rate. The
 *     account code is the product's, else its sub department's, else its
 *     department's, else the venue's default sales account.
 *   * Service charge and gratuities are lines of their own (no VAT unless the
 *     venue maps otherwise). Vouchers, points and deposits taken off a bill
 *     without a payment row for them are negative lines.
 *   * Refunds (epos_till_events kind 'refund') are negative lines at the VAT
 *     of the lines refunded, and come off the tenders the bill was paid by.
 *   * Payments: epos_payments by method (applied: cash less change), less
 *     refunds, each into the account the venue mapped for that method.
 *   * Whatever is left between the two (pennies of rounding, or money the till
 *     recorded in a way not covered above) goes on a "Difference" line to the
 *     rounding account. Over DIFF_LIMIT the day needs a person to look before
 *     it is sent: the nightly job holds it, Send now still works.
 *   * A day that comes to less than nothing is a credit note.
 *
 * Pure functions apart from loadDay(), so the tests need no database.
 */
'use strict';

const { taxWithin, sqlDateTime } = require('./reports');

/** Above this (pence) a day's difference holds the automatic send. */
const DIFF_LIMIT = 5;

/** Methods a bill-level reduction may also have been tendered as. */
const REDUCTIONS = [
  { field: 'voucher_minor', method: 'voucher', kind: 'voucher', label: 'Vouchers' },
  { field: 'points_value_minor', method: 'points', kind: 'points', label: 'Points redeemed' },
  { field: 'deposit_minor', method: 'deposit', kind: 'deposit', label: 'Deposits used' },
];

const pad = (n) => String(n).padStart(2, '0');

/** "2026-12-14" -> the trading window [from, to) as Dates, day starting at `startHour` UK wall-clock. */
function dayWindow(day, startHour = 4) {
  const [y, m, d] = String(day).split('-').map(Number);
  const from = new Date(y, m - 1, d, startHour, 0, 0);
  const to = new Date(y, m - 1, d + 1, startHour, 0, 0);
  to.setSeconds(to.getSeconds() - 1);
  return { from, to };
}

/** The day before `ymd` ("YYYY-MM-DD"). */
function dayBefore(ymd, n = 1) {
  const [y, m, d] = String(ymd).split('-').map(Number);
  const t = new Date(Date.UTC(y, m - 1, d - n));
  return `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`;
}

/** Normalise a tender method to a mapping key: "Card" -> "card". */
const methodKey = (m) => String(m || 'other').trim().toLowerCase().replace(/[^a-z0-9]+/g, '_') || 'other';

/** VAT percentage to a mapping key: 20 -> "20", 5.0 -> "5", 12.5 -> "12.5". */
const rateKey = (p) => String(Math.round((Number(p) || 0) * 100) / 100);

/**
 * Read one day from MySQL. `scope` narrows to a site's tills:
 * { sql: ' AND o.terminal IN (...)', params } with alias `o.`, and the same
 * with `e.` for till events (eventSql).
 */
async function loadDay({ pool, office, day, startHour = 4, scope = null }) {
  const { from, to } = dayWindow(day, startHour);
  const win = [office, sqlDateTime(from), sqlDateTime(to)];
  const oScope = scope ? scope.sql : '';
  const oParams = scope ? scope.params : [];
  const eScope = scope ? scope.eventSql : '';

  const [lines] = await pool.query(
    `SELECT l.order_id, l.line_no, l.quantity, l.unit_price_minor, l.tax_percentage,
            COALESCE(l.discount_minor, 0) AS discount_minor,
            COALESCE(o.discount_minor, 0) AS order_discount_minor,
            NULLIF(TRIM(p.accounting_code), '') AS product_code,
            NULLIF(TRIM(g.accounting_code), '') AS group_code,
            NULLIF(TRIM(d.accounting_code), '') AS department_code
       FROM epos_order_lines l
       JOIN epos_orders o ON o.id = l.order_id
       LEFT JOIN bo_products p ON p.pluid = l.plu_id AND p.email = o.email
       LEFT JOIN bo_product_groups g ON g.email = o.email AND g.group_name = p.group_name
       LEFT JOIN bo_product_departments d ON d.email = o.email AND d.department_name = p.department_name
      WHERE o.email = ? AND o.closed_at BETWEEN ? AND ?${oScope}`,
    [...win, ...oParams]
  );
  const [orders] = await pool.query(
    `SELECT o.id, COALESCE(o.total_minor, 0) AS total_minor,
            COALESCE(o.service_minor, 0) AS service_minor, COALESCE(o.gratuity_minor, 0) AS gratuity_minor,
            COALESCE(o.voucher_minor, 0) AS voucher_minor, COALESCE(o.points_value_minor, 0) AS points_value_minor,
            COALESCE(o.deposit_minor, 0) AS deposit_minor
       FROM epos_orders o
      WHERE o.email = ? AND o.closed_at BETWEEN ? AND ?${oScope}`,
    [...win, ...oParams]
  );
  const [payments] = await pool.query(
    `SELECT pay.order_id, pay.method, COALESCE(pay.applied_minor, pay.amount_minor) AS amount_minor
       FROM epos_payments pay
       JOIN epos_orders o ON o.id = pay.order_id
      WHERE o.email = ? AND o.closed_at BETWEEN ? AND ?${oScope}`,
    [...win, ...oParams]
  );
  const [refunds] = await pool
    .query(
      `SELECT e.id, e.order_id, e.amount_minor, e.line_nos
         FROM epos_till_events e
        WHERE e.office = ? AND e.kind = 'refund' AND e.at BETWEEN ? AND ?${eScope}`,
      [...win, ...oParams]
    )
    .catch(() => [[]]);

  // A refund is usually of an earlier day's bill: fetch those bills' lines and
  // payments too, to know its VAT, account and tenders.
  const known = new Set(orders.map((o) => o.id));
  const missing = [...new Set(refunds.map((r) => r.order_id).filter((id) => id && !known.has(id)))];
  let refundLines = [];
  let refundPayments = [];
  if (missing.length) {
    const marks = missing.map(() => '?').join(', ');
    [refundLines] = await pool.query(
      `SELECT l.order_id, l.line_no, l.quantity, l.unit_price_minor, l.tax_percentage,
              COALESCE(l.discount_minor, 0) AS discount_minor, 0 AS order_discount_minor,
              NULLIF(TRIM(p.accounting_code), '') AS product_code,
              NULLIF(TRIM(g.accounting_code), '') AS group_code,
              NULLIF(TRIM(d.accounting_code), '') AS department_code
         FROM epos_order_lines l
         JOIN epos_orders o ON o.id = l.order_id
         LEFT JOIN bo_products p ON p.pluid = l.plu_id AND p.email = o.email
         LEFT JOIN bo_product_groups g ON g.email = o.email AND g.group_name = p.group_name
         LEFT JOIN bo_product_departments d ON d.email = o.email AND d.department_name = p.department_name
        WHERE o.email = ? AND l.order_id IN (${marks})`,
      [office, ...missing]
    );
    [refundPayments] = await pool.query(
      `SELECT pay.order_id, pay.method, COALESCE(pay.applied_minor, pay.amount_minor) AS amount_minor
         FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id
        WHERE o.email = ? AND pay.order_id IN (${marks})`,
      [office, ...missing]
    );
  }
  return { lines, orders, payments, refunds, refundLines, refundPayments };
}

/** Share each bill's own discount across its lines by worth (largest lines take the pennies). */
function lineMoney(lines) {
  const byOrder = new Map();
  lines.forEach((l, i) => {
    const list = byOrder.get(l.order_id) || [];
    list.push(i);
    byOrder.set(l.order_id, list);
  });
  const gross = lines.map((l) => Math.round((Number(l.quantity) || 0) * Number(l.unit_price_minor || 0)) - (Number(l.discount_minor) || 0));
  const out = gross.slice();
  for (const idx of byOrder.values()) {
    const bill = Number(lines[idx[0]].order_discount_minor) || 0;
    if (!bill) continue;
    const worth = idx.reduce((t, i) => t + Math.max(0, gross[i]), 0);
    if (worth <= 0) continue;
    let given = 0;
    for (const i of idx) {
      const s = Math.floor((bill * Math.max(0, gross[i])) / worth);
      out[i] -= s;
      given += s;
    }
    const order = idx.slice().sort((a, b) => gross[b] - gross[a]);
    for (let k = 0; given < bill; k = (k + 1) % order.length, given++) out[order[k]] -= 1;
  }
  return out;
}

const codeOf = (line, defaultCode) => line.product_code || line.group_code || line.department_code || defaultCode || null;

/**
 * Build the Xero document for a day.
 * `m` is the venue's mapping: { sales_default, service, gratuity, voucher,
 * points, deposit, rounding, refunds?, tender: { cash: '090', ... },
 * tax: { '20': 'OUTPUT2', '0': 'ZERORATEDOUTPUT' }, no_vat_tax }.
 * Returns { type, lines, payments, totals, problems, held }.
 */
function buildDay(data, m = {}) {
  const problems = [];
  const tender = m.tender || {};
  const taxMap = m.tax || {};
  // Never assumed (certification checkpoint 7): the venue picks it.
  const noVat = m.no_vat_tax || null;

  // ---- sales side ---------------------------------------------------------
  const groups = new Map(); // `${code}|${rate}` -> { code, rate, gross, tax }
  const add = (code, rate, gross, label = null) => {
    if (!gross) return;
    const key = `${code}|${rateKey(rate)}|${label || ''}`;
    const g = groups.get(key) || { code, rate: rateKey(rate), gross: 0, tax: 0, label };
    g.gross += gross;
    g.tax += taxWithin(gross, rate);
    groups.set(key, g);
  };

  const money = lineMoney(data.lines);
  data.lines.forEach((l, i) => add(codeOf(l, m.sales_default), l.tax_percentage, money[i]));

  let service = 0;
  let gratuity = 0;
  const paid = new Map(); // order -> Set(methodKey)
  for (const p of data.payments) {
    const set = paid.get(p.order_id) || new Set();
    set.add(methodKey(p.method));
    paid.set(p.order_id, set);
  }
  const reductions = { voucher: 0, points: 0, deposit: 0 };
  for (const o of data.orders) {
    service += Number(o.service_minor) || 0;
    gratuity += Number(o.gratuity_minor) || 0;
    for (const r of REDUCTIONS) {
      const v = Number(o[r.field]) || 0;
      const tendered = paid.get(o.id);
      if (v > 0 && !(tendered && (tendered.has(r.method) || tendered.has(r.method + 's')))) reductions[r.kind] += v;
    }
  }
  if (service) add(m.service || m.sales_default, 0, service, 'Service charge');
  if (gratuity) add(m.gratuity || m.service || m.sales_default, 0, gratuity, 'Gratuities');
  for (const r of REDUCTIONS) {
    if (reductions[r.kind]) add(m[r.kind] || m.sales_default, 0, -reductions[r.kind], r.label);
  }

  // ---- payments -----------------------------------------------------------
  const tenders = new Map();
  const take = (method, minor) => {
    const k = methodKey(method);
    tenders.set(k, (tenders.get(k) || 0) + minor);
  };
  for (const p of data.payments) take(p.method, Number(p.amount_minor) || 0);

  // ---- refunds ------------------------------------------------------------
  const allLines = [...data.lines, ...(data.refundLines || [])];
  const allMoney = [...money, ...lineMoney(data.refundLines || [])];
  const allPays = [...data.payments, ...(data.refundPayments || [])];
  let refundTotal = 0;
  for (const r of data.refunds || []) {
    const amount = Math.abs(Number(r.amount_minor) || 0);
    if (!amount) continue;
    refundTotal += amount;
    const wanted = String(r.line_nos || '').split(/[,\s]+/).filter(Boolean).map(Number);
    let src = allLines.map((l, i) => ({ l, v: allMoney[i] })).filter((x) => x.l.order_id && x.l.order_id === r.order_id);
    if (wanted.length) {
      const picked = src.filter((x) => wanted.includes(Number(x.l.line_no)));
      if (picked.length) src = picked;
    }
    // Split the refund over the source lines by worth; no source -> default account, no VAT.
    const worth = src.reduce((t, x) => t + Math.max(0, x.v), 0);
    if (!worth) {
      add(m.refunds || m.sales_default, 0, -amount, 'Refunds');
    } else {
      let left = amount;
      src.forEach((x, k) => {
        const part = k === src.length - 1 ? left : Math.round((amount * Math.max(0, x.v)) / worth);
        left -= part;
        add(m.refunds || codeOf(x.l, m.sales_default), x.l.tax_percentage, -part, m.refunds ? 'Refunds' : null);
      });
    }
    // Comes off the tenders the bill was paid by, in proportion; else cash.
    const pays = allPays.filter((p) => p.order_id && p.order_id === r.order_id && Number(p.amount_minor) > 0);
    const paidSum = pays.reduce((t, p) => t + Number(p.amount_minor), 0);
    if (!paidSum) take('cash', -amount);
    else {
      let left = amount;
      pays.forEach((p, k) => {
        const part = k === pays.length - 1 ? left : Math.round((amount * Number(p.amount_minor)) / paidSum);
        left -= part;
        take(p.method, -part);
      });
    }
  }

  // ---- balance ------------------------------------------------------------
  let salesGross = [...groups.values()].reduce((t, g) => t + g.gross, 0);
  const paidTotal = [...tenders.values()].reduce((t, v) => t + v, 0);
  const difference = paidTotal - salesGross;
  if (difference) {
    add(m.rounding || m.sales_default, 0, difference, 'Difference (EPOS rounding)');
    salesGross += difference;
  }
  const held = Math.abs(difference) > DIFF_LIMIT;
  if (held) problems.push(`Payments and sales differ by ${(difference / 100).toFixed(2)}: check the day before sending.`);

  // ---- to Xero lines ------------------------------------------------------
  const credit = salesGross < 0;
  const sign = credit ? -1 : 1;
  const lines = [...groups.values()]
    .filter((g) => g.gross)
    .sort((a, b) => (a.label || '').localeCompare(b.label || '') || String(a.code).localeCompare(String(b.code)) || Number(b.rate) - Number(a.rate))
    .map((g) => {
      // Goods at 0% are zero-rated sales (Xero's zero-rated rate); service,
      // tips, reductions and the difference are outside VAT (no_vat_tax).
      const outside = g.label && g.label !== 'Refunds' && Number(g.rate) === 0;
      const taxType = outside ? noVat : (taxMap[g.rate] || (Number(g.rate) === 0 ? noVat : null));
      if (!g.code) problems.push(`No account for ${g.label || 'sales'}: set the default sales account.`);
      if (!taxType) problems.push(outside ? 'No Xero tax rate chosen for money outside VAT (service, tips, differences).' : `No Xero tax rate mapped for VAT ${g.rate}%.`);
      return {
        Description: g.label || `Sales${Number(g.rate) ? ` (VAT ${g.rate}%)` : ' (no VAT)'}`,
        Quantity: 1,
        UnitAmount: (sign * g.gross) / 100,
        AccountCode: g.code,
        TaxType: taxType || null,
      };
    });

  const payments = [...tenders.entries()]
    .filter(([, v]) => v)
    .map(([method, v]) => {
      if (!tender[method]) problems.push(`No Xero account mapped for payments by ${method}.`);
      return { method, account: tender[method] || null, amount: (sign * v) / 100 };
    });
  if (payments.some((p) => p.amount < 0)) {
    problems.push('A tender is below zero for the day (refunds larger than takings): send it by hand after checking.');
  }

  const taxTotal = [...groups.values()].reduce((t, g) => t + g.tax, 0);
  return {
    type: credit ? 'ACCRECCREDIT' : 'ACCREC',
    lines,
    payments,
    totals: {
      gross_minor: salesGross,
      tax_minor: taxTotal,
      paid_minor: paidTotal,
      refunds_minor: refundTotal,
      difference_minor: difference,
      bills: data.orders.length,
    },
    problems: [...new Set(problems)],
    held: held || payments.some((p) => p.amount < 0),
    empty: !data.orders.length && !(data.refunds || []).length,
  };
}

/** The Xero Invoice (or CreditNote) body for a built day. */
function xeroDocument(built, { day, reference, contactId, contactName, invoiceId = null, currency = null, url = null }) {
  const doc = {
    Type: built.type,
    Contact: contactId ? { ContactID: contactId } : { Name: contactName || 'Vesopa EPOS Sales' },
    Date: day,
    DueDate: day,
    LineAmountTypes: 'Inclusive',
    Reference: reference,
    Status: 'AUTHORISED',
    LineItems: built.lines,
  };
  if (currency) doc.CurrencyCode = currency;
  // "Go to Vesopa EPOS" on the invoice in Xero (invoices only take a Url).
  if (url && built.type === 'ACCREC') doc.Url = url;
  if (built.type === 'ACCREC') {
    doc.InvoiceNumber = reference;
    if (invoiceId) doc.InvoiceID = invoiceId;
  } else {
    doc.CreditNoteNumber = reference;
    if (invoiceId) doc.CreditNoteID = invoiceId;
  }
  return doc;
}

module.exports = { DIFF_LIMIT, dayWindow, dayBefore, methodKey, rateKey, loadDay, lineMoney, buildDay, xeroDocument };
