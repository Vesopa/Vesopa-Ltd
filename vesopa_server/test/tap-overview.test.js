/**
 * Vesopa Go's Reports > Overview (src/tap_overview.js) and the numbers sent
 * beside each report's text (/api/tap/reports/run, raw). The database is a
 * short list of sales, narrowed by the parameters each query is given.
 *
 *   node test/tap-overview.test.js
 */
process.env.EXPRESS_SECRET_KEY = process.env.EXPRESS_SECRET_KEY || 'tap-test-sealing-key';

const assert = require('assert');
const http = require('http');
const express = require('express');

const { issueTerminalToken } = require('../src/auth');
const tap = require('../src/tap');
const { tapOverviewRoutes, periodAsked, periodBefore, rawCell } = require('../src/tap_overview');
const { sqlDateTime } = require('../src/reports');

const SECRET = 'overview-secret';
const OFFICE = 'kitchen@venue.test';
const NOW = new Date(2026, 11, 25, 14, 30, 0); // a Friday, half past two

const sale = (at, total_minor, x = {}) => ({ email: OFFICE, at, total_minor, terminal: 'BAR-PC', clerk: 'Mo', covers: 0, tips: 0, off: 0, method: 'card', product: 'Pint', department: 'Bar', quantity: 1, ...x });
let sales = [];
let refunds = [];
let missing = null; // a table or column this database does not have yet
let seen = [];

/** The rows a query's own WHERE would leave, read from its parameters. */
function narrowed(rows, s, args, column) {
  const [office, from, to, ...terminals] = args;
  return rows.filter((r) => r.email === office && r.at >= from && r.at <= to
    && (s.includes(`${column}.terminal IS NULL OR`) ? !r.terminal : !terminals.length || terminals.includes(r.terminal)));
}
function grouped(rows, key, extra = () => ({})) {
  const by = new Map();
  for (const r of rows) {
    const k = key(r);
    const g = by.get(k) || { k, count: 0, total_minor: 0, quantity: 0 };
    g.count += 1; g.total_minor += r.total_minor; g.quantity += r.quantity;
    by.set(k, g);
  }
  return [...by.values()].sort((a, b) => b.total_minor - a.total_minor).map((g) => ({ ...g, ...extra(g) }));
}
const clerks = { 1: { name: 'Mo', pin: '1111', grp: 5, is_manager: 1 }, 2: { name: 'Sam', pin: '2222', grp: 6, is_manager: 0 } };
const pool = {
  async query(sql, args = []) {
    const s = sql.replace(/\s+/g, ' ').trim();
    seen.push({ s, args });
    if (missing && s.includes(missing)) { const e = new Error('no table'); e.code = 'ER_NO_SUCH_TABLE'; throw e; }
    if (s.includes('FROM bo_clarks c')) { const c = args[1] === OFFICE ? clerks[args[0]] : null; return [c ? [c] : []]; }
    if (s.startsWith('SELECT name FROM offices')) return [[{ name: 'The Vesopa Kitchen' }]];
    if (s.includes('FROM bo_terminals')) {
      return [[
        { kind: 'till', terminal_no: 1, name: null, device_name: 'BAR-PC', revoked_at: null },
        { kind: 'till', terminal_no: 1, name: null, device_name: 'OLD-BAR-PC', revoked_at: new Date() },
        { kind: 'go', terminal_no: 2, name: null, device_name: 'IPAD', revoked_at: null },
      ]];
    }
    if (s.startsWith('SELECT DISTINCT terminal FROM epos_orders')) return [[...new Set(sales.map((r) => r.terminal))].filter(Boolean).map((terminal) => ({ terminal }))];
    if (s.includes('FROM epos_till_events')) {
      const rows = narrowed(refunds, s, args, 'e');
      return [[{ count: rows.length, total_minor: rows.reduce((a, r) => a + r.total_minor, 0) }]];
    }
    if (!s.includes('epos_orders o')) return [[]];
    const rows = narrowed(sales, s, args, 'o');
    if (s.includes('DATE_FORMAT')) {
      const n = s.includes("'%Y-%m-%d %H'") ? 13 : s.includes("'%Y-%m-%d'") ? 10 : 7;
      return [grouped(rows, (r) => r.at.slice(0, n), (g) => ({ bucket: g.k }))];
    }
    if (s.includes('AS last_at')) {
      const sum = (k) => String(rows.reduce((a, r) => a + r[k], 0)); // MySQL sends a SUM as text
      const last = rows.map((r) => r.at).sort().pop();
      return [[{ sales: rows.length, net_minor: sum('total_minor'), covers: sum('covers'), tips_minor: sum('tips'), discount_minor: sum('off'), last_at: last ? new Date(last.replace(' ', 'T')) : null }]];
    }
    if (s.includes('FROM epos_payments')) return [grouped(rows, (r) => r.method, (g) => ({ method: g.k }))];
    if (s.includes('AS department')) return [grouped(rows, (r) => r.department, (g) => ({ department: g.k }))];
    if (s.includes('SELECT l.name')) return [grouped(rows, (r) => r.product, (g) => ({ name: g.k })).slice(0, 25)];
    if (s.includes('AS clerk')) return [grouped(rows, (r) => r.clerk, (g) => ({ clerk: g.k }))];
    if (s.includes('GROUP BY o.terminal')) return [grouped(rows, (r) => r.terminal, (g) => ({ terminal: g.k }))];
    return [[]];
  },
};

const listen = async (app) => {
  const server = http.createServer(app);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  return server;
};
const post = async (server, path, body, token) => {
  const r = await fetch(`http://127.0.0.1:${server.address().port}${path}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) }, body: JSON.stringify(body),
  });
  return { status: r.status, body: await r.json().catch(() => null) };
};

let done = 0;
const check = async (name, fn) => { await fn(); done += 1; console.log(`  ok  ${name}`); };

async function main() {
  class TapError extends Error { constructor(status, message) { super(message); this.status = status; } }
  const app = express();
  app.use(tapOverviewRoutes({
    pool, TapError, clock: () => NOW,
    terminal: (req, res, next) => { req.office = OFFICE; next(); },
    send: (res, e, next) => (e instanceof TapError ? res.status(e.status).json({ error: e.message }) : next(e)),
    reportReader: async () => ({}),
  }));
  app.use((e, req, res, next) => { res.status(500).json({ error: e.message }); void next; });
  const fixed = await listen(app);
  // The same route where it lives, behind the real terminal token and PIN.
  const live = await listen(express().use(tap.tapRoutes({ pool, secret: SECRET, fetchImpl: async () => ({ ok: false, json: async () => ({}) }) })));
  const token = issueTerminalToken({ officeEmail: OFFICE, officeId: 1, email: 'manager@example.com' }, SECRET);
  const ask = async (body) => { seen = []; return post(fixed, '/api/tap/reports/overview', body); };

  try {
    await check('a terminal and a manager only', async () => {
      const go = (body, t = token) => post(live, '/api/tap/reports/overview', body, t);
      assert.strictEqual((await go({ period: 'today' }, null)).status, 401);
      assert.strictEqual((await go({ period: 'today', clerk_id: 1, pin: '9' })).status, 403);
      assert.strictEqual((await go({ period: 'today', clerk_id: 2, pin: '2222' })).status, 403);
      const ok = await go({ period: 'today', clerk_id: 1, pin: '1111' });
      assert.strictEqual(ok.status, 200);
      assert.strictEqual(ok.body.label, 'Today');
    });

    await check('today beside yesterday to the same time, by the hour', async () => {
      sales = [
        sale('2026-12-25 11:05:00', 1000, { covers: 2, tips: 100 }),
        sale('2026-12-25 11:40:00', 500, { method: 'cash', clerk: 'Sam', off: 50 }),
        sale('2026-12-25 13:10:00', 1501, { terminal: 'IPAD', product: 'Pie', department: 'Food', quantity: 0.5 }),
        sale('2026-12-24 10:15:00', 700),
        sale('2026-12-24 14:20:00', 300),
        sale('2026-12-24 21:00:00', 9000), // after half past two: not yet fair
        sale('2026-12-25 12:00:00', 99999, { email: 'other@venue.test' }),
      ];
      refunds = [
        { email: OFFICE, at: '2026-12-25 12:30:00', total_minor: 400, terminal: 'BAR-PC' },
        { email: OFFICE, at: '2026-12-24 20:00:00', total_minor: 800, terminal: 'BAR-PC' },
      ];
      const { status, body } = await ask({ period: 'today' });
      assert.strictEqual(status, 200);
      assert.deepStrictEqual(
        [body.sales, body.net_minor, body.average_minor, body.covers, body.tips_minor, body.discount_minor, body.refunds_minor, body.refund_count],
        [3, 3001, 1000, 2, 100, 50, 400, 1]);
      assert.deepStrictEqual(body.previous, { label: 'Yesterday to the same time', sales: 2, net_minor: 1000, average_minor: 500, refunds_minor: 0 });
      assert.strictEqual(body.series.unit, 'hour');
      assert.deepStrictEqual(body.series.points, [
        { key: '2026-12-25T10:00', label: '10:00', total_minor: 0, count: 0, previous_minor: 700 },
        { key: '2026-12-25T11:00', label: '11:00', total_minor: 1500, count: 2, previous_minor: 0 },
        { key: '2026-12-25T12:00', label: '12:00', total_minor: 0, count: 0, previous_minor: 0 },
        { key: '2026-12-25T13:00', label: '13:00', total_minor: 1501, count: 1, previous_minor: 0 },
        { key: '2026-12-25T14:00', label: '14:00', total_minor: 0, count: 0, previous_minor: 300 },
      ]);
      assert.deepStrictEqual(body.payments, [{ method: 'card', count: 2, total_minor: 2501 }, { method: 'cash', count: 1, total_minor: 500 }]);
      assert.deepStrictEqual(body.products, [{ name: 'Pie', quantity: 0.5, total_minor: 1501 }, { name: 'Pint', quantity: 2, total_minor: 1500 }]);
      assert.deepStrictEqual(body.departments.map((d) => d.name), ['Food', 'Bar']);
      assert.deepStrictEqual(body.staff[0], { name: 'Mo', count: 2, total_minor: 2501 });
      assert.deepStrictEqual(body.terminals, [{ name: 'Vesopa Go 2', count: 1, total_minor: 1501 }, { name: 'Terminal 1', count: 2, total_minor: 1500 }]);
      assert.strictEqual(body.terminal_label, 'All terminals');
    });

    await check('every query is this venue\'s own, and never grouped by a column of the same name', async () => {
      const money = seen.filter((x) => /epos_/.test(x.s));
      assert.ok(money.length <= 11, `a handful of sums, not ${money.length}`);
      for (const x of money) {
        assert.strictEqual(x.args[0], OFFICE, x.s);
        assert.ok(!/GROUP BY name\b/.test(x.s), 'GROUP BY name is the line\'s own name, not the department');
      }
    });

    await check('one terminal, a name two computers have had, and unknown', async () => {
      sales = [sale('2026-12-25 09:00:00', 100), sale('2026-12-25 09:00:00', 20, { terminal: 'OLD-BAR-PC' }), sale('2026-12-25 09:00:00', 3, { terminal: 'IPAD' }), sale('2026-12-25 09:00:00', 4, { terminal: null })];
      refunds = [{ email: OFFICE, at: '2026-12-25 09:30:00', total_minor: 7, terminal: 'IPAD' }];
      const by = async (terminal) => { const { body } = await ask({ period: 'today', terminal }); return [body.net_minor, body.refunds_minor, body.terminal_label]; };
      assert.deepStrictEqual(await by(undefined), [127, 7, 'All terminals']);
      assert.deepStrictEqual(await by('IPAD'), [3, 7, 'Vesopa Go 2']);
      assert.deepStrictEqual(await by('named:Terminal 1'), [120, 0, 'Terminal 1']);
      assert.deepStrictEqual(await by('named:Nothing'), [0, 0, 'Nothing'], 'an unknown name matches nothing, never everything');
      assert.deepStrictEqual(await by('__unknown__'), [4, 0, 'Unknown terminal']);
    });

    await check('days with nothing sold are noughts, and this month stops at today', async () => {
      sales = [sale('2026-12-01 12:00:00', 100), sale('2026-12-25 12:00:00', 200), sale('2026-11-01 12:00:00', 50), sale('2026-11-30 12:00:00', 999)];
      refunds = [];
      const { body } = await ask({ period: 'this_month' });
      assert.strictEqual(body.series.unit, 'day');
      assert.strictEqual(body.series.points.length, 25);
      assert.deepStrictEqual(body.series.points[0], { key: '2026-12-01', label: 'Tue 1 Dec', total_minor: 100, count: 1, previous_minor: 50 });
      assert.deepStrictEqual(body.series.points[1], { key: '2026-12-02', label: 'Wed 2 Dec', total_minor: 0, count: 0, previous_minor: 0 });
      assert.strictEqual(body.previous.net_minor, 50, 'November only as far as the 25th');
    });

    await check('a year by the month, beside the year before', async () => {
      sales = [sale('2026-01-31 12:00:00', 100), sale('2026-12-02 12:00:00', 5), sale('2025-01-02 12:00:00', 40), sale('2025-12-31 12:00:00', 999)];
      const { body } = await ask({ period: 'this_year' });
      assert.strictEqual(body.series.unit, 'month');
      assert.strictEqual(body.series.points.length, 12);
      assert.deepStrictEqual(body.series.points[0], { key: '2026-01-01', label: 'Jan', total_minor: 100, count: 1, previous_minor: 40 });
      assert.strictEqual(body.previous.net_minor, 40);
      const old = await ask({ period: 'last_year' });
      assert.strictEqual(old.body.net_minor, 1039);
      assert.strictEqual(old.body.series.points.length, 12);
    });

    await check('the period before each period', () => {
      const before = (period, x = {}, now = NOW) => {
        const p = periodBefore(period, periodAsked({ period, ...x }, now), now);
        return p && [sqlDateTime(p.from), sqlDateTime(p.to), p.label];
      };
      assert.deepStrictEqual(before('yesterday'), ['2026-12-23 00:00:00', '2026-12-23 23:59:59', 'The day before']);
      assert.deepStrictEqual(before('last_7_days'), ['2026-12-12 00:00:00', '2026-12-18 14:30:00', 'The 7 days before']);
      assert.deepStrictEqual(before('last_30_days').slice(0, 2), ['2026-10-27 00:00:00', '2026-11-25 14:30:00']);
      assert.deepStrictEqual(before('this_week').slice(0, 2), ['2026-12-14 00:00:00', '2026-12-18 14:30:00']);
      assert.deepStrictEqual(before('last_week').slice(0, 2), ['2026-12-07 00:00:00', '2026-12-13 23:59:59']);
      assert.deepStrictEqual(before('last_month').slice(0, 2), ['2026-10-01 00:00:00', '2026-10-31 23:59:59'], 'all 31 days of October');
      assert.deepStrictEqual(before('last_year').slice(0, 2), ['2024-01-01 00:00:00', '2024-12-31 23:59:59']);
      assert.deepStrictEqual(before('custom', { from: '2026-12-03', to: '2026-12-01' }), ['2026-11-28 00:00:00', '2026-11-30 23:59:59', 'The 3 days before'], 'typed backwards');
      assert.deepStrictEqual(before('custom', { from: '2026-12-11T18:00', to: '2026-12-12T02:00' }).slice(0, 2), ['2026-12-10 18:00:00', '2026-12-11 02:00:59'], 'a night beside the night before');
      assert.deepStrictEqual(before('this_month', {}, new Date(2027, 1, 28, 12)).slice(0, 2), ['2027-01-01 00:00:00', '2027-01-28 12:00:00']);
      for (const day of [29, 30, 31]) {
        assert.deepStrictEqual(before('this_month', {}, new Date(2027, 2, day, 12)).slice(0, 2), ['2027-02-01 00:00:00', '2027-02-28 23:59:59'], `on ${day} March all of February has gone by`);
      }
      assert.deepStrictEqual(before('this_year', {}, new Date(2028, 1, 29, 12)).slice(0, 2), ['2027-01-01 00:00:00', '2027-02-28 23:59:59']);
      assert.strictEqual(before('custom', { from: '2027-01-01', to: '2027-01-02' }), null, 'a period that has not begun');
    });

    await check('months of picked dates are set beside the same stretch of days before', async () => {
      // 10 March to 20 June, 103 days; the 103 before it begin on 27 November.
      sales = [
        sale('2026-03-12 12:00:00', 500), sale('2026-06-20 23:30:00', 70),
        sale('2025-11-26 23:59:59', 9999), // a day too early
        sale('2025-11-27 12:00:00', 1), // day 1, beside 10 March
        sale('2025-12-18 12:00:00', 20), // day 22, beside 31 March
        sale('2025-12-19 12:00:00', 300), // day 23, beside 1 April
        sale('2026-03-09 23:59:59', 4000), // the last day, beside 20 June
      ];
      const { body } = await ask({ period: 'custom', from: '2026-03-10', to: '2026-06-20' });
      assert.strictEqual(body.series.unit, 'month');
      assert.deepStrictEqual(body.series.points.map((p) => [p.label, p.total_minor, p.previous_minor]),
        [['Mar', 500, 21], ['Apr', 0, 300], ['May', 0, 0], ['Jun', 70, 4000]]);
      assert.strictEqual(body.previous.net_minor, 4321);
      assert.strictEqual(body.series.points.reduce((a, p) => a + p.previous_minor, 0), body.previous.net_minor, 'the bars add up to the figure');
    });

    await check('discounts are everything taken off, a clerk\'s own discount included', async () => {
      sales = [sale('2026-12-25 11:00:00', 900, { off: 100 })];
      await ask({ period: 'today' });
      const totals = seen.find((x) => x.s.includes('AS last_at')).s;
      for (const c of ['discount_minor', 'voucher_minor', 'points_value_minor', 'promo_minor']) assert.ok(totals.includes(`COALESCE(o.${c}, 0)`), c);
    });

    await check('a database without one of the extras still has its takings', async () => {
      sales = [sale('2026-12-25 11:00:00', 900), sale('2026-12-25 12:00:00', 301)];
      missing = 'o.gratuity_minor';
      const { status, body } = await ask({ period: 'today' });
      missing = null;
      assert.strictEqual(status, 200);
      assert.deepStrictEqual([body.sales, body.net_minor, body.average_minor, body.tips_minor], [2, 1201, 601, 0]);
    });

    await check('the night the clocks change, no hour is drawn twice or lost', () => {
      // Its own process: the zone is the server's, set before anything runs.
      const { execFileSync } = require('child_process');
      const code = `
        const { periodAsked, periodBefore, unitOf, seriesOf } = require('./src/tap_overview');
        const day = (d) => new Map(Array.from({ length: 24 }, (_, h) => [d + ' ' + String(h).padStart(2, '0'), { count: 1, total_minor: 2 ** h }]));
        const out = [];
        for (const [now, today, was] of [[new Date(2026, 2, 30, 23, 59, 59), '2026-03-30', '2026-03-29'], [new Date(2026, 2, 29, 23, 59, 59), '2026-03-29', '2026-03-28'], [new Date(2026, 9, 25, 23, 59, 59), '2026-10-25', '2026-10-24']]) {
          const range = periodAsked({ period: 'today' }, now);
          const before = periodBefore('today', range, now);
          const points = seriesOf({ unit: unitOf(range), range, until: now, before, now: day(today), then: day(was) });
          out.push([points.length, points.reduce((a, p) => a + p.total_minor, 0), points.reduce((a, p) => a + p.previous_minor, 0)]);
        }
        console.log(JSON.stringify(out));`;
      const all = 2 ** 24 - 1;
      const said = execFileSync(process.execPath, ['-e', code], { cwd: require('path').join(__dirname, '..'), env: { ...process.env, TZ: 'Europe/London' } });
      assert.deepStrictEqual(JSON.parse(String(said)), [[24, all, all], [24, all, all], [24, all, all]]);
    });

    await check('the 31st is not set beside the 30th', async () => {
      sales = [sale('2026-10-31 12:00:00', 10), sale('2026-09-30 12:00:00', 7)];
      const app2 = express().use(tapOverviewRoutes({ pool, TapError, clock: () => new Date(2026, 10, 5, 12), terminal: (q, r, n) => { q.office = OFFICE; n(); }, send: (r, e, n) => n(e), reportReader: async () => ({}) }));
      const s2 = await listen(app2);
      const { body } = await post(s2, '/api/tap/reports/overview', { period: 'last_month' });
      s2.close();
      assert.deepStrictEqual(body.series.points.slice(-2).map((p) => [p.key, p.previous_minor]), [['2026-10-30', 7], ['2026-10-31', null]]);
    });

    await check('a till whose clock is ahead moves how far today has got', async () => {
      sales = [sale('2026-12-25 15:20:00', 100), sale('2026-12-24 15:10:00', 60), sale('2026-12-24 16:00:00', 999)];
      assert.strictEqual((await ask({ period: 'today' })).body.previous.net_minor, 60);
    });

    await check('an empty period, and a database without the events table', async () => {
      sales = []; refunds = [];
      missing = 'epos_till_events';
      const { status, body } = await ask({ period: 'custom', from: '2026-11-02', to: '2026-11-02' });
      missing = null;
      assert.strictEqual(status, 200);
      assert.strictEqual(body.label, '2 Nov 2026');
      assert.deepStrictEqual([body.sales, body.average_minor, body.refunds_minor], [0, 0, 0]);
      assert.deepStrictEqual(body.series, { unit: 'hour', points: [] });
    });

    await check('a period or a date we cannot run is a plain 400', async () => {
      for (const body of [{}, { period: 'constructor' }, { period: 'custom' }, { period: 'custom', from: '2026-02-31', to: '2026-03-02' },
        { period: 'custom', from: 'x', to: '2026-03-02' }, { period: 'custom', from: '1900-01-01', to: '2026-03-02' }]) {
        const r = await ask(body);
        assert.strictEqual(r.status, 400, JSON.stringify(body));
        assert.ok(r.body.error && !/undefined|Error/.test(r.body.error), r.body.error);
      }
    });

    await check('a report\'s cells as numbers beside their text', async () => {
      assert.strictEqual(rawCell({ a: '1250' }, { key: 'a', type: 'money' }), 1250);
      assert.strictEqual(rawCell({}, { key: 'a', type: 'percent' }), null);
      assert.strictEqual(rawCell({ a: null }, { key: 'a', type: 'number' }), null);
      assert.strictEqual(rawCell({ a: 0.5 }, { key: 'a', type: 'number' }), 0.5);
      assert.strictEqual(rawCell({ a: '' }, { key: 'a', type: 'text' }), null);
      sales = [sale('2026-12-25 11:05:00', 1000)];
      const { status, body } = await post(live, '/api/tap/reports/run', { report: 'financial_summary', period: 'today', clerk_id: 1, pin: '1111' }, token);
      assert.strictEqual(status, 200);
      const general = body.sections.find((x) => x.title === 'General');
      assert.deepStrictEqual(general.rows[0], { values: ['Gratuities', '0', '£0.00'], raw: ['Gratuities', 0, 0] });
      assert.strictEqual(general.total.raw.length, general.columns.length);
      assert.strictEqual(typeof general.total.raw[2], 'number');
      assert.ok(body.highlights.length > 3, 'the figure cards still go through');
    });

    console.log(`tap-overview.test.js: ${done} passed`);
  } finally {
    fixed.close();
    live.close();
  }
}

main().catch((e) => { console.error(e); process.exit(1); });
