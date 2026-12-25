/**
 * Vesopa Go's Reports > Overview over any period (owner, 2026-12-25): "in the
 * reports there is no options like today ... I want a proper options here with
 * proper charts, graphs and everything".
 *
 *   POST /api/tap/reports/overview { period, from?, to?, terminal?, clerk_id, pin }
 *
 * The sums of /api/tap/today, by the same day boundary, over any period
 * the back office's reports know and for one terminal or all of them, next to
 * the period before it. A year is a dozen indexed sums, never a read of its
 * rows.
 *
 * Times are the database's own wall-clock times, as in reports.js: nothing
 * here converts a time zone.
 */
const express = require('express');
const { RANGES, UNKNOWN_TERMINAL, resolveRange, sqlDateTime } = require('./reports');
const { tillLabels } = require('./till_sites');

const DAY = 24 * 60 * 60 * 1000;
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/** Days a chart can still show one by one; past that it goes by month. */
const MOST_DAYS = 62;
const MOST_YEARS = 10;

const num = (v) => Number(v) || 0;
const whole = (v) => Math.round(num(v));
const pad = (n) => String(n).padStart(2, '0');
const isMissing = (e) => e && (e.code === 'ER_BAD_FIELD_ERROR' || e.code === 'ER_NO_SUCH_TABLE');

const midnight = (d) => new Date(d.getFullYear(), d.getMonth(), d.getDate());
/** Whole days from one date to another, whatever the clocks did between. */
const daysBetween = (a, b) => Math.round((midnight(b) - midnight(a)) / DAY);

/** `date` moved by whole days, or by whole months (the 31st becomes the 30th). */
function moved(date, { days = 0, months = 0 }) {
  const out = new Date(date);
  if (months) {
    out.setDate(1);
    out.setMonth(out.getMonth() + months);
    const last = new Date(out.getFullYear(), out.getMonth() + 1, 0).getDate();
    out.setDate(Math.min(date.getDate(), last));
  }
  if (days) out.setDate(out.getDate() + days);
  return out;
}

const dayText = (d) => `${d.getDate()} ${MONTHS[d.getMonth()]} ${d.getFullYear()}`;

// ---- what was asked for ------------------------------------------------------

/** A typed date must be a real one: JavaScript turns 31 February into 3 March. */
function realDate(value) {
  const m = /^(\d{4})-(\d{2})-(\d{2})(?:[T ]\d{2}:\d{2}(?::\d{2})?(?:\.\d+)?)?$/.exec(String(value || '').trim());
  if (!m) return false;
  const d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]));
  return d.getMonth() === Number(m[2]) - 1 && d.getDate() === Number(m[3]);
}

/** { from, to, label } of a period, or { error } in plain words. */
function periodAsked({ period, from, to }, now) {
  const key = String(period || '');
  if (!Object.hasOwn(RANGES, key)) return { error: 'That is not a period we know.' };
  if (key !== 'custom') {
    const label = RANGES[key].label;
    return { ...resolveRange(key, { now }), label: label[0] + label.slice(1).toLowerCase() };
  }
  if (!realDate(from) || !realDate(to)) return { error: 'Pick a start date and an end date.' };
  const range = resolveRange('custom', { from: String(from).trim(), to: String(to).trim(), now });
  if (!range) return { error: 'Pick a start date and an end date.' };
  if (moved(range.from, { months: 12 * MOST_YEARS }) <= range.to) return { error: `Pick ${MOST_YEARS} years or less.` };
  const same = daysBetween(range.from, range.to) === 0;
  return { ...range, label: same ? dayText(range.from) : `${dayText(range.from)} to ${dayText(range.to)}` };
}

/**
 * What a period is fairly compared with, as the back office's assistant does
 * it (ai_metrics.js): the same stretch just before it. A week is set beside
 * the same weekdays a week earlier and a month beside the month before, or a
 * Monday would be judged against a Friday night.
 *
 * A period still running is compared only up to the same point: today to
 * 14:30 against yesterday to 14:30, never against the whole of yesterday.
 * Null when the period has not begun.
 */
function periodBefore(period, range, now) {
  if (range.from > now) return null;
  const running = now < range.to;
  const n = daysBetween(range.from, range.to);
  const steps = {
    today: [{ days: 1 }, 'Yesterday to the same time'],
    yesterday: [{ days: 1 }, 'The day before'],
    this_week: [{ days: 7 }, 'Last week to the same point'],
    last_week: [{ days: 7 }, 'The week before'],
    this_month: [{ months: 1 }, 'Last month to the same point'],
    last_month: [{ months: 1 }, 'The month before'],
    this_year: [{ months: 12 }, 'Last year to the same point'],
    last_year: [{ months: 12 }, 'The year before'],
  };
  let [step, label] = steps[period] || [];
  if (!step) {
    // As many days back as clears the period itself. Seven days are whole
    // days; 18:00 to 02:00 clears itself the night before.
    const days = Math.max(1, moved(range.to, { days: -n }) >= range.from ? n + 1 : n);
    step = { days };
    label = days === 1 ? 'The day before' : `The ${days} days before`;
  }
  const back = { days: -(step.days || 0), months: -(step.months || 0) };
  let to = moved(running ? now : range.to, back);
  // A finished month's match ends where the month begins, so a 30-day
  // November is set beside all 31 days of October. And on 30 March all of
  // February has gone by, not February up to the same time on its 28th.
  if (step.months && !running) to = new Date(range.from.getTime() - 1);
  else if (step.months && to.getDate() !== now.getDate()) to = new Date(to.getFullYear(), to.getMonth(), to.getDate() + 1, 0, 0, 0, -1);
  return { from: moved(range.from, back), to, back, label };
}

// ---- the chart ---------------------------------------------------------------

/** Hours for up to a day, days for up to two months, months past that. */
function unitOf(range) {
  if (range.to - range.from <= DAY + 60 * 60 * 1000) return 'hour';
  return daysBetween(range.from, range.to) < MOST_DAYS ? 'day' : 'month';
}

const BUCKET = { hour: '%Y-%m-%d %H', day: '%Y-%m-%d', month: '%Y-%m' };

/*
 * The chart is worked out on the clock on the wall, held as if it were UTC.
 * With the server's own zone, the hour the clocks jump over in March landed on
 * the one after it, and that hour of the day before was drawn twice.
 */
const wall = (d) => new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate(), d.getHours(), d.getMinutes(), d.getSeconds()));
const wallAt = (at, { months = 0, days = 0, hours = 0 }) =>
  new Date(Date.UTC(at.getUTCFullYear(), at.getUTCMonth() + months, at.getUTCDate() + days, at.getUTCHours() + hours));

/** A moment as its bucket in the SQL above: "2026-12-25 14", "2026-12-25" or "2026-12". */
const bucketOf = (unit, at) => at.toISOString().slice(0, { hour: 13, day: 10, month: 7 }[unit]).replace('T', ' ');

/** Every bucket from one moment to another. */
function bucketsBetween(unit, from, to) {
  const out = [];
  const step = { hour: { hours: 1 }, day: { days: 1 }, month: { months: 1 } }[unit];
  let at = new Date(Date.UTC(from.getUTCFullYear(), from.getUTCMonth(), unit === 'month' ? 1 : from.getUTCDate(), unit === 'hour' ? from.getUTCHours() : 0));
  while (at <= to) {
    out.push(at);
    at = wallAt(at, step);
  }
  return out;
}

/** The start of a bucket as a date the app can read, and its short name. */
function pointName(unit, at, manyYears) {
  const day = at.toISOString().slice(0, 10);
  const month = MONTHS[at.getUTCMonth()];
  if (unit === 'hour') return { key: `${day}T${pad(at.getUTCHours())}:00`, label: `${pad(at.getUTCHours())}:00` };
  if (unit === 'day') return { key: day, label: `${DAYS[at.getUTCDay()]} ${at.getUTCDate()} ${month}` };
  return { key: day, label: manyYears ? `${month} ${at.getUTCFullYear()}` : month };
}

/**
 * The chart's points, gaps as noughts. `now` and `then` are the sums by bucket
 * of this period and the one before (by day, for months of picked dates);
 * `until` is as far as the period has got, so this month does not trail off in
 * days that have not happened.
 */
function seriesOf({ unit, range, until, before, now, then }) {
  const end = until < range.to && until >= range.from ? until : range.to;
  const buckets = bucketsBetween(unit, wall(range.from), wall(unit === 'hour' ? range.to : end));
  const manyYears = range.from.getFullYear() !== range.to.getFullYear();
  // Dates picked freely rarely start on the 1st, so their months do not pair
  // up: 10 March to 20 June has four, and the 103 days before it five. Each
  // old day is moved on to the month it is set beside instead.
  const byDays = before && monthsOfPickedDates(unit, before);
  const onto = new Map();
  if (byDays) {
    for (const [day, r] of then) {
      const month = bucketOf(unit, wallAt(new Date(day), { days: -before.back.days }));
      onto.set(month, (onto.get(month) || 0) + r.total_minor);
    }
  }
  const points = buckets.map((at) => {
    const row = now.get(bucketOf(unit, at)) || { count: 0, total_minor: 0 };
    let previous = null;
    if (byDays) previous = onto.get(bucketOf(unit, at)) || 0;
    else if (before) {
      const was = wallAt(at, before.back);
      // 31 March has no match in February: no figure, rather than the 28th's.
      const matched = was <= wall(before.to) && (!before.back.months || was.getUTCDate() === at.getUTCDate());
      if (matched) previous = (then.get(bucketOf(unit, was)) || { total_minor: 0 }).total_minor;
    }
    return { ...pointName(unit, at, manyYears), total_minor: row.total_minor, count: row.count, previous_minor: previous };
  });
  if (unit !== 'hour') return points;
  // Only the hours a venue trades: a bar's morning is not worth ten noughts.
  const traded = points.map((p) => p.count > 0 || p.total_minor !== 0 || num(p.previous_minor) !== 0);
  const first = traded.indexOf(true);
  return first < 0 ? [] : points.slice(first, traded.lastIndexOf(true) + 1);
}

/** A chart by month whose period before is a number of days, not of months. */
const monthsOfPickedDates = (unit, before) => unit === 'month' && !before.back.months;

// ---- the route ---------------------------------------------------------------

/**
 * The terminal filter as reports.js takes it (its resolveTerminal, which it
 * keeps to itself): one computer name, the unknown sentinel, or every
 * computer that has been the till of that name.
 */
async function terminalAsked({ pool, office, asked, labels }) {
  if (!asked) return { filter: null, label: 'All terminals' };
  if (asked === UNKNOWN_TERMINAL) return { filter: asked, label: 'Unknown terminal' };
  if (!asked.startsWith('named:')) return { filter: asked, label: labels.of(asked).label || asked };
  const label = asked.slice('named:'.length);
  const [rows] = await pool
    .query('SELECT DISTINCT terminal FROM epos_orders WHERE email = ? AND terminal IS NOT NULL', [office])
    .catch(() => [[]]);
  const raws = rows.map((r) => r.terminal).filter((raw) => labels.of(raw).label === label);
  // A name nothing answers to matches nothing, never everything.
  return { filter: raws.length ? raws : ['\u0000'], label };
}

/** One terminal, or all of them, exactly as financialSummary narrows them. */
function terminalWhere(alias, filter) {
  if (filter === UNKNOWN_TERMINAL) return { sql: ` AND (${alias}.terminal IS NULL OR ${alias}.terminal = '')`, params: [] };
  if (!filter) return { sql: '', params: [] };
  return Array.isArray(filter)
    ? { sql: ` AND ${alias}.terminal IN (${filter.map(() => '?').join(', ')})`, params: filter }
    : { sql: ` AND ${alias}.terminal = ?`, params: [filter] };
}

function tapOverviewRoutes({ pool, terminal, send, reportReader, TapError, clock = () => new Date() }) {
  const router = express.Router();

  router.post('/api/tap/reports/overview', terminal, express.json(), async (req, res, next) => {
    try {
      const b = req.body || {};
      const office = req.office;
      await reportReader(office, b);
      const now = clock();
      const range = periodAsked(b, now);
      if (range.error) throw new TapError(400, range.error);

      const asked = String(b.terminal || '').trim() || null;
      const labels = await tillLabels(pool, office).catch(() => ({ of: (raw) => ({ label: raw, hidden: false }) }));
      const { filter, label: terminalLabel } = await terminalAsked({ pool, office, asked, labels });

      // A database without a column or table yet leaves that part empty.
      const q = async (sql, params) => {
        try { return (await pool.query(sql, params))[0]; } catch (e) {
          if (isMissing(e)) return [];
          throw e;
        }
      };
      const sales = terminalWhere('o', filter);
      const w = `o.email = ? AND o.closed_at BETWEEN ? AND ?${sales.sql}`;
      const within = (r) => [office, sqlDateTime(r.from), sqlDateTime(r.to), ...sales.params];
      const params = within(range);
      const events = terminalWhere('e', filter);
      const refundsIn = async (r) => {
        const [row] = await q(`SELECT COUNT(*) AS count, COALESCE(SUM(ABS(e.amount_minor)), 0) AS total_minor
            FROM epos_till_events e
           WHERE e.office = ? AND e.kind = 'refund' AND e.at BETWEEN ? AND ?${events.sql}`,
        [office, sqlDateTime(r.from), sqlDateTime(r.to), ...events.params]);
        return { count: num(row && row.count), total_minor: whole(row && row.total_minor) };
      };
      const unit = unitOf(range);
      const byTime = async (r, by) => {
        const rows = await q(`SELECT DATE_FORMAT(o.closed_at, '${BUCKET[by]}') AS bucket, COUNT(*) AS count,
            COALESCE(SUM(o.total_minor), 0) AS total_minor
          FROM epos_orders o WHERE ${w} GROUP BY bucket ORDER BY bucket`, within(r));
        return new Map(rows.map((x) => [String(x.bucket), { count: num(x.count), total_minor: whole(x.total_minor) }]));
      };

      // Everything taken off the bills, as the back office's dashboard adds it.
      // Both tills file deals and the clerk's or member's discount as
      // discount_minor, so without it a 10% staff discount read as nothing.
      const [totals] = await q(`SELECT COUNT(*) AS sales, COALESCE(SUM(o.total_minor), 0) AS net_minor,
          COALESCE(SUM(o.covers), 0) AS covers, COALESCE(SUM(o.gratuity_minor), 0) AS tips_minor,
          COALESCE(SUM(COALESCE(o.discount_minor, 0) + COALESCE(o.voucher_minor, 0)
            + COALESCE(o.points_value_minor, 0) + COALESCE(o.promo_minor, 0)), 0) AS discount_minor,
          MAX(o.closed_at) AS last_at
        FROM epos_orders o WHERE ${w}`, params);
      const t = totals || {};

      // How far the period has got. The tills' clock can be ahead of this
      // server's, so a sale already in the period counts as the time.
      const lastAt = t.last_at ? new Date(t.last_at) : null;
      const until = range.from <= now && now < range.to && lastAt && lastAt > now ? lastAt : now;
      const before = periodBefore(b.period, range, until);

      // Two at a time: the sums of the sales, and the heavier sums of the
      // lines, so one iPad never holds the whole pool.
      const lines = (async () => ({
        departments: await q(`SELECT COALESCE(NULLIF(TRIM(p.department_name), ''), 'Unassigned') AS department,
            COALESCE(SUM(l.quantity * l.unit_price_minor), 0) AS total_minor, COALESCE(SUM(l.quantity), 0) AS quantity
          FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
          LEFT JOIN bo_products p ON p.pluid = l.plu_id AND p.email = o.email
          WHERE ${w} GROUP BY department ORDER BY total_minor DESC LIMIT 50`, params),
        products: await q(`SELECT l.name AS name, COALESCE(SUM(l.quantity), 0) AS quantity,
            COALESCE(SUM(l.quantity * l.unit_price_minor), 0) AS total_minor
          FROM epos_order_lines l JOIN epos_orders o ON o.id = l.order_id
          WHERE ${w} GROUP BY l.name ORDER BY total_minor DESC LIMIT 25`, params),
      }))();
      const orders = (async () => ({
        series: await byTime(range, unit),
        old: before ? await byTime(before, monthsOfPickedDates(unit, before) ? 'day' : unit) : new Map(),
        refunds: await refundsIn(range),
        oldRefunds: before ? await refundsIn(before) : null,
        payments: await q(`SELECT pay.method AS method, COUNT(*) AS count,
            COALESCE(SUM(COALESCE(pay.applied_minor, pay.amount_minor)), 0) AS total_minor
          FROM epos_payments pay JOIN epos_orders o ON o.id = pay.order_id
          WHERE ${w} GROUP BY pay.method ORDER BY total_minor DESC`, params),
        staff: await q(`SELECT COALESCE(NULLIF(o.clerk_name, ''), 'No clerk recorded') AS clerk, COUNT(*) AS count,
            COALESCE(SUM(o.total_minor), 0) AS total_minor
          FROM epos_orders o WHERE ${w} GROUP BY clerk ORDER BY total_minor DESC LIMIT 50`, params),
        terminals: await q(`SELECT o.terminal AS terminal, COUNT(*) AS count, COALESCE(SUM(o.total_minor), 0) AS total_minor
          FROM epos_orders o WHERE ${w} GROUP BY o.terminal`, params),
      }))();
      const [l, o] = await Promise.all([lines, orders]);

      const sum = (map, k) => [...map.values()].reduce((a, r) => a + r[k], 0);
      const average = (net, count) => (count > 0 ? Math.round(net / count) : 0);
      // A database without one of the extras (tips, vouchers) still has its takings.
      const sold = totals ? num(t.sales) : sum(o.series, 'count');
      const net = totals ? whole(t.net_minor) : sum(o.series, 'total_minor');
      const oldSales = sum(o.old, 'count');
      const oldNet = sum(o.old, 'total_minor');
      res.set('Cache-Control', 'no-store');
      res.json({
        from: range.from.toISOString(),
        to: range.to.toISOString(),
        label: range.label,
        terminal_label: terminalLabel,
        sales: sold,
        net_minor: net,
        average_minor: average(net, sold),
        covers: num(t.covers),
        tips_minor: whole(t.tips_minor),
        discount_minor: whole(t.discount_minor),
        refunds_minor: o.refunds.total_minor,
        refund_count: o.refunds.count,
        previous: before ? {
          label: before.label,
          sales: oldSales,
          net_minor: oldNet,
          average_minor: average(oldNet, oldSales),
          refunds_minor: o.oldRefunds.total_minor,
        } : null,
        series: { unit, points: seriesOf({ unit, range, until, before, now: o.series, then: o.old }) },
        payments: o.payments.map((r) => ({ method: r.method, count: num(r.count), total_minor: whole(r.total_minor) })),
        departments: l.departments.map((r) => ({ name: r.department, total_minor: whole(r.total_minor), quantity: quantity(r.quantity) })),
        products: l.products.map((r) => ({ name: r.name, quantity: quantity(r.quantity), total_minor: whole(r.total_minor) })),
        staff: o.staff.map((r) => ({ name: r.clerk, count: num(r.count), total_minor: whole(r.total_minor) })),
        terminals: terminalRows(o.terminals, labels),
      });
    } catch (e) { send(res, e, next); }
  });

  return router;
}

/** Half a kilo stays 0.5; a sum of doubles does not become 3.0000000000000004. */
const quantity = (v) => Math.round(num(v) * 1000) / 1000;

/**
 * Takings by till, by the names the reports use. Two computers that have both
 * been Terminal 1 are one row, and tills hidden from reports share one, so the
 * rows still add up to the takings.
 */
function terminalRows(rows, labels) {
  const by = new Map();
  for (const r of rows) {
    const raw = String(r.terminal || '').trim();
    const l = raw ? labels.of(raw) : { label: 'Unknown terminal' };
    const name = l.hidden ? 'Other tills' : l.label;
    const row = by.get(name) || { name, count: 0, total_minor: 0 };
    row.count += num(r.count);
    row.total_minor += whole(r.total_minor);
    by.set(name, row);
  }
  return [...by.values()].sort((a, b) => b.total_minor - a.total_minor);
}

/**
 * A report's cell as a number a chart can use (money in minor units), or its
 * text. Blank exactly where the printed cell is blank (formatCell).
 */
function rawCell(row, column) {
  const value = row[column.key];
  const blank = value === null || value === undefined || value === '';
  if (column.type === 'money') return whole(value);
  if (column.type === 'percent') return blank ? null : num(value);
  if (column.type === 'number') return value === null ? null : num(value);
  return blank ? null : String(value);
}

module.exports = { tapOverviewRoutes, rawCell, periodAsked, periodBefore, unitOf, seriesOf };
