/**
 * Charts for the back office.
 *
 * Hand-rolled SVG rather than a charting library: the admin is deliberately a
 * no-build vanilla-JS app, and pulling in a bundled library would either mean
 * adding a build step or loading a CDN script the page's CSP forbids. These
 * cover what a venue actually looks at — trend over time, share of a total,
 * and comparison between named things.
 *
 * Everything is drawn from data the server has already aggregated, so no chart
 * here iterates over raw sales rows.
 */

const Charts = (() => {
  const NS = 'http://www.w3.org/2000/svg';

  /** Text going into SVG must be escaped exactly as it would be for HTML. */
  const esc = (v) =>
    String(v ?? '').replace(/[&<>"']/g, (c) => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
    })[c]);

  const sym = () => (typeof curSym === 'function' ? curSym() : '£');
  const money = (minor) =>
    `${sym()}${((Number(minor) || 0) / 100).toLocaleString('en-GB', {
      minimumFractionDigits: 2, maximumFractionDigits: 2,
    })}`;

  const compact = (minor) => {
    const v = (Number(minor) || 0) / 100;
    if (Math.abs(v) >= 1000) return `${sym()}${(v / 1000).toFixed(1)}k`;
    return `${sym()}${v.toFixed(0)}`;
  };

  /**
   * The palette, read off the stylesheet rather than written here.
   *
   * It used to be a fixed magenta-and-violet ramp — `#b5179e` filled the
   * Takings chart and the payment donut, `#7209b7` the ranked bars — which is
   * where the venue's "change the tiles to our Green from the light
   * lilac/purple" came from. Those values belonged to no part of the brand and
   * appeared nowhere else in the product.
   *
   * They now live as `--chart-1` … `--chart-8` in `style.css`, beside every
   * other colour, and are declared once per theme. That matters for more than
   * tidiness: the back office has a real Night mode, and a series colour that
   * reads on white is not the same colour that reads on near-black. Resolving
   * them at draw time is what lets the two differ.
   *
   * Falls back to the literals if a stylesheet has not loaded — a chart with no
   * colour draws nothing at all, which looks like a broken page rather than a
   * missing variable.
   */
  const FALLBACK = ['#7fa50c', '#4b8ef5', '#f5a524', '#30a46c', '#8b5cf6',
    '#e5484d', '#0ea5b7', '#b0781f'];

  function token(name, fallback) {
    const value = getComputedStyle(document.documentElement)
      .getPropertyValue(name)
      .trim();
    return value || fallback;
  }

  /** The series colours for the theme in force right now. */
  function palette() {
    return FALLBACK.map((hex, i) => token(`--chart-${i + 1}`, hex));
  }

  /** The one colour a single-series chart uses: the Vesopa green. */
  const primary = () => token('--chart-1', FALLBACK[0]);

  /**
   * Turn `var(--chart-3)` into the hex it currently stands for.
   *
   * Callers name a series rather than a colour, which is what lets the same
   * dashboard read correctly in Day and in Night. It has to be resolved here
   * rather than handed to the SVG, because two things downstream need a real
   * value: `stop-color` on a gradient, and the gradient's own id, which is
   * built out of the colour so that two charts on one page do not share one —
   * `cg-ar(--chart-3)` is not an id, and the area under the line would come out
   * unfilled with nothing in the console to say why.
   */
  function resolve(colour) {
    const named = /^var\(\s*(--[\w-]+)\s*\)$/.exec(String(colour || ''));
    return named ? token(named[1], FALLBACK[0]) : colour;
  }

  function empty(el, message = 'No data yet.') {
    el.innerHTML = `<p class="muted small chart-empty">${esc(message)}</p>`;
  }

  /**
   * Line/area chart over time.
   *
   * `rows` is [{ label, value }]. Values are minor units; the axis is
   * formatted compactly so a busy venue's £12,400 does not overflow the gutter.
   */
  /**
   * Tap or hover a bar, a point or a slice and its figure shows (owner,
   * 2026-12-11: "tap or hover to each bar or circular portion should show the
   * tooltips"). One floating label for the page; anything with data-tip.
   */
  let tipEl = null;
  let tipTimer = null;
  function tipShow(target, x, y) {
    if (!tipEl) {
      tipEl = document.createElement('div');
      tipEl.className = 'chart-tip';
      tipEl.setAttribute('role', 'status');
      document.body.appendChild(tipEl);
    }
    const [head, value] = String(target.getAttribute('data-tip')).split('\n');
    tipEl.innerHTML = `<span>${esc(head)}</span><b>${esc(value || '')}</b>`;
    tipEl.classList.add('show');
    const r = tipEl.getBoundingClientRect();
    const left = Math.min(window.innerWidth - r.width - 8, Math.max(8, x - r.width / 2));
    const top = y - r.height - 12 < 8 ? y + 16 : y - r.height - 12;
    tipEl.style.left = `${Math.round(left)}px`;
    tipEl.style.top = `${Math.round(top)}px`;
    // A slice and its legend line light together.
    const scope = target.closest('.donut-wrap') || target.closest('svg');
    const svg = scope && (scope.matches('svg') ? scope : scope.querySelector('svg'));
    if (scope && svg) {
      document.querySelectorAll('svg.has-on').forEach((o) => { if (o !== svg) { o.classList.remove('has-on'); o.querySelectorAll('.is-on').forEach((n) => n.classList.remove('is-on')); } });
      scope.querySelectorAll('.is-on').forEach((n) => n.classList.remove('is-on'));
      svg.classList.add('has-on');
      const key = target.getAttribute('data-i');
      scope.querySelectorAll(`[data-i="${key}"]`).forEach((n) => n.classList.add('is-on'));
    }
  }
  function tipHide() {
    if (tipEl) tipEl.classList.remove('show');
    document.querySelectorAll('svg.has-on').forEach((svg) => {
      svg.classList.remove('has-on');
      (svg.closest('.donut-wrap') || svg).querySelectorAll('.is-on').forEach((n) => n.classList.remove('is-on'));
    });
  }
  if (typeof document !== 'undefined' && document.addEventListener) {
    const at = (e) => {
      const t = e.target && e.target.closest && e.target.closest('[data-tip]');
      if (!t) return null;
      const box = t.getBoundingClientRect();
      const x = e.clientX || box.left + box.width / 2;
      return { t, x, y: Math.min(e.clientY || box.top, box.top + 4) };
    };
    document.addEventListener('pointerover', (e) => {
      if (e.pointerType !== 'mouse') return;
      const hit = at(e);
      if (hit) tipShow(hit.t, hit.x, hit.y);
    });
    document.addEventListener('pointerout', (e) => {
      if (e.pointerType === 'mouse' && e.target.closest && e.target.closest('[data-tip]')) tipHide();
    });
    document.addEventListener('pointerdown', (e) => {
      if (e.pointerType === 'mouse') return;
      const hit = at(e);
      clearTimeout(tipTimer);
      if (!hit) return tipHide();
      tipShow(hit.t, hit.x, hit.y);
      tipTimer = setTimeout(tipHide, 3000);
    }, { passive: true });
    // A finger sliding along a chart: the figure under it follows (a touch
    // keeps its first target, so ask what is under the finger now).
    document.addEventListener('pointermove', (e) => {
      if (e.pointerType === 'mouse' || !e.buttons) return;
      const under = document.elementFromPoint(e.clientX, e.clientY);
      const t = under && under.closest && under.closest('svg [data-tip]');
      if (!t || !t.closest('.home-spark, .chart')) return;
      clearTimeout(tipTimer);
      tipShow(t, e.clientX, Math.min(e.clientY, t.getBoundingClientRect().top + 4));
      tipTimer = setTimeout(tipHide, 3000);
    }, { passive: true });
    window.addEventListener('scroll', () => { if (tipEl && tipEl.classList.contains('show')) tipHide(); }, { passive: true, capture: true });
  }

  /** The size a chart is drawn at: the box's real width, and taller on a phone. */
  function frame(el, height) {
    const w = Math.round(el.clientWidth || (el.parentElement && el.parentElement.clientWidth) || 800);
    const phone = w < 600;
    const h = phone ? Math.round(Math.max(height, Math.min(300, w * 0.68))) : height;
    return { w: Math.max(260, w), h, phone, real: Math.round(el.clientWidth || 0) };
  }

  /** Redrawn at the new width when the window changes size. */
  const drawn = new Set();
  let resizeTimer = null;
  if (typeof window !== 'undefined' && window.addEventListener) {
    window.addEventListener('resize', () => {
      clearTimeout(resizeTimer);
      resizeTimer = setTimeout(() => {
        for (const el of [...drawn]) {
          if (!el.isConnected) { drawn.delete(el); continue; }
          const d = el.__chart;
          if (d && Math.abs((el.clientWidth || 0) - d.w) > 8) d.fn(el, d.rows, { ...d.opts, still: true });
        }
      }, 180);
    });
  }
  // A chart drawn while its box was hidden (no width yet) is drawn again,
  // still, once the box has a size; and again when that size changes.
  const sized = typeof ResizeObserver === 'function'
    ? new ResizeObserver((entries) => {
      for (const en of entries) {
        const el = en.target;
        const d = el.__chart;
        const cw = Math.round(en.contentRect.width);
        if (d && cw > 0 && Math.abs(cw - d.w) > 8) d.fn(el, d.rows, { ...d.opts, still: true });
      }
    })
    : null;
  const remember = (el, fn, rows, opts, w) => {
    const keep = el.__chart || {};
    el.__chart = { ...keep, fn, rows, opts, w };
    drawn.add(el);
    if (sized && !el.__sized) { el.__sized = true; sized.observe(el); }
  };
  const quiet = () => typeof window !== 'undefined' && window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  function line(el, rows, opts = {}) {
    const { height = 200, format = money } = opts;
    if (!rows?.length) return empty(el);
    const colour = resolve(opts.colour) || primary();
    const { w, h, phone } = frame(el, height);
    const pad = { top: 16, right: 14, bottom: 26, left: phone ? 40 : 52 };
    const innerW = w - pad.left - pad.right;
    const innerH = h - pad.top - pad.bottom;
    const values = rows.map((r) => Number(r.value) || 0);
    const max = Math.max(...values, 1);
    // Always anchored at zero: a floating baseline exaggerates small changes.
    const x = (i) => pad.left + (rows.length === 1 ? innerW / 2 : (i / (rows.length - 1)) * innerW);
    const y = (v) => pad.top + innerH - (v / max) * innerH;
    const points = rows.map((r, i) => `${x(i).toFixed(1)},${y(Number(r.value) || 0).toFixed(1)}`);
    const base = pad.top + innerH;
    const area = rows.length === 1
      ? `M${x(0) - 24},${base} L${x(0)},${y(values[0])} L${x(0) + 24},${base} Z`
      : `M${pad.left},${base} L${points.join(' L')} L${x(rows.length - 1)},${base} Z`;
    const ticks = [0, 0.25, 0.5, 0.75, 1].map((f) => ({ v: max * f, y: pad.top + innerH - f * innerH }));
    const step = Math.max(1, Math.ceil(rows.length / (phone ? 5 : 8)));
    const slot = rows.length === 1 ? innerW : innerW / (rows.length - 1);
    const first = !el.__chart && !opts.still && !quiet();
    const gid = `cg-${Math.random().toString(36).slice(2, 8)}`;
    el.innerHTML = `
      <svg class="chart chart-line${first ? ' grow' : ''}" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}" role="img" aria-label="Trend chart">
        <defs><linearGradient id="${gid}" x1="0" x2="0" y1="0" y2="1">
          <stop offset="0%" stop-color="${colour}" stop-opacity="0.28"/><stop offset="100%" stop-color="${colour}" stop-opacity="0"/>
        </linearGradient></defs>
        ${ticks.map((t) => `<line x1="${pad.left}" x2="${w - pad.right}" y1="${t.y}" y2="${t.y}" class="chart-grid"/>
          <text x="${pad.left - 8}" y="${t.y + 4}" class="chart-axis" text-anchor="end">${esc(compact(t.v))}</text>`).join('')}
        <path class="chart-area" d="${area}" fill="url(#${gid})"/>
        ${rows.length > 1 ? `<polyline class="chart-stroke" pathLength="1" points="${points.join(' ')}" fill="none" stroke="${colour}" stroke-width="2.5" stroke-linejoin="round" stroke-linecap="round"/>` : ''}
        ${rows.map((r, i) => `<line class="chart-guide" data-i="${i}" x1="${x(i)}" x2="${x(i)}" y1="${pad.top}" y2="${base}"/>`).join('')}
        ${rows.map((r, i) => `<circle class="chart-dot" data-i="${i}" cx="${x(i)}" cy="${y(Number(r.value) || 0)}" r="4" fill="var(--card, #fff)" stroke="${colour}" stroke-width="2.2"/>`).join('')}
        ${rows.map((r, i) => (i % step === 0 || i === rows.length - 1) ? `<text x="${x(i)}" y="${h - 8}" class="chart-axis" text-anchor="${rows.length > 1 && i === rows.length - 1 ? 'end' : rows.length > 1 && i === 0 ? 'start' : 'middle'}">${esc(r.label)}</text>` : '').join('')}
        ${rows.map((r, i) => `<rect class="chart-hit" data-i="${i}" data-tip="${esc(r.label)}&#10;${esc(format(r.value))}"
            x="${Math.max(pad.left - 6, x(i) - slot / 2)}" y="${pad.top}" width="${Math.min(slot, innerW + 12)}" height="${innerH}" fill="transparent"/>`).join('')}
      </svg>`;
    remember(el, line, rows, opts, el.clientWidth ? w : 0);
  }

  /** Vertical bars — trade by hour, takings by weekday. They grow from where they were. */
  function bar(el, rows, opts = {}) {
    const { height = 200, format = money } = opts;
    if (!rows?.length) return empty(el);
    const colour = resolve(opts.colour) || primary();
    const { w, h, phone } = frame(el, height);
    const pad = { top: 16, right: 10, bottom: 26, left: phone ? 40 : 52 };
    const innerW = w - pad.left - pad.right;
    const innerH = h - pad.top - pad.bottom;
    const max = Math.max(...rows.map((r) => Number(r.value) || 0), 1);
    const slot = innerW / rows.length;
    const barW = Math.max(4, Math.min(slot * 0.62, 46));
    const ticks = [0, 0.5, 1].map((f) => ({ v: max * f, y: pad.top + innerH - f * innerH }));
    // What each bar stood at before, by label, so a sale grows its own bar.
    const before = (el.__chart && el.__chart.heights) || null;
    const heights = {};
    const still = opts.still || quiet();
    el.innerHTML = `
      <svg class="chart chart-bars" viewBox="0 0 ${w} ${h}" width="${w}" height="${h}" role="img" aria-label="Bar chart">
        ${ticks.map((t) => `<line x1="${pad.left}" x2="${w - pad.right}" y1="${t.y}" y2="${t.y}" class="chart-grid"/>
          <text x="${pad.left - 8}" y="${t.y + 4}" class="chart-axis" text-anchor="end">${esc(compact(t.v))}</text>`).join('')}
        ${rows.map((r, i) => {
          const v = Number(r.value) || 0;
          const bh = Math.max((v / max) * innerH, v > 0 ? 2 : 0);
          heights[r.label] = bh;
          const bx = pad.left + i * slot + (slot - barW) / 2;
          const by = pad.top + innerH - bh;
          const was = before ? (before[r.label] || 0) : 0;
          const from = bh > 0 ? Math.min(1, was / bh) : 1;
          return `<rect class="chart-bar" data-i="${i}" x="${bx}" y="${by}" width="${barW}" height="${bh}" rx="4" fill="${r.colour || colour}"
                    ${still || Math.abs(from - 1) < 0.001 ? '' : `style="transform:scaleY(${from.toFixed(3)});animation-delay:${Math.min(i * 18, 240)}ms" data-grow="1"`}/>`;
        }).join('')}
        ${rows.map((r, i) => {
          const step = Math.max(1, Math.ceil(rows.length / (phone ? 8 : 12)));
          if (i % step !== 0 && i !== rows.length - 1) return '';
          return `<text x="${pad.left + i * slot + slot / 2}" y="${h - 8}" class="chart-axis" text-anchor="middle">${esc(r.label)}</text>`;
        }).join('')}
        ${rows.map((r, i) => `<rect class="chart-hit" data-i="${i}" data-tip="${esc(r.label)}&#10;${esc(format(r.value))}"
            x="${pad.left + i * slot}" y="${pad.top}" width="${slot}" height="${innerH}" fill="transparent"/>`).join('')}
      </svg>`;
    remember(el, bar, rows, opts, el.clientWidth ? w : 0);
    el.__chart.heights = heights;
    // Then to where they are now.
    const grow = el.querySelectorAll('[data-grow]');
    if (grow.length) requestAnimationFrame(() => requestAnimationFrame(() => grow.forEach((g) => { g.style.transform = 'scaleY(1)'; })));
  }

  /** Donut — share of a total, e.g. cash vs card. Slices sweep to their new share. */
  function donut(el, rows, opts = {}) {
    const { size = 190, thickness = 26, format = money } = opts;
    const data = (rows || []).filter((r) => (Number(r.value) || 0) > 0);
    if (!data.length) return empty(el);
    const total = data.reduce((s, r) => s + (Number(r.value) || 0), 0);
    const r = size / 2 - thickness / 2;
    const c = size / 2;
    const C = 2 * Math.PI * r;
    const series = palette();
    const before = (el.__chart && el.__chart.slices) || null;
    const still = opts.still || quiet();
    const slices = {};
    let offset = 0;
    const segs = data.map((row, i) => {
      const value = Number(row.value) || 0;
      const fraction = value / total;
      const dash = fraction * C;
      slices[row.label] = { dash, offset };
      const was = before ? before[row.label] || { dash: 0, offset } : { dash: 0, offset: 0 };
      const colourOf = resolve(row.colour) || series[i % series.length];
      const seg = { i, colourOf, dash, offset, was, label: row.label, value, fraction };
      offset += dash;
      return seg;
    });
    el.innerHTML = `
      <div class="donut-wrap">
        <svg class="donut" viewBox="-6 -6 ${size + 12} ${size + 12}" width="${size + 12}" height="${size + 12}" role="img" aria-label="Share chart">
          ${segs.map((s) => `<circle class="donut-seg" data-i="${s.i}" cx="${c}" cy="${c}" r="${r}" fill="none" stroke="${s.colourOf}" stroke-width="${thickness}"
                stroke-dasharray="${still ? s.dash : s.was.dash} ${C}" stroke-dashoffset="${-(still ? s.offset : s.was.offset)}"
                data-dash="${s.dash}" data-off="${-s.offset}" transform="rotate(-90 ${c} ${c})"
                data-tip="${esc(s.label)}&#10;${esc(format(s.value))} · ${(s.fraction * 100).toFixed(0)}%"/>`).join('')}
          <text x="${c}" y="${c - 4}" text-anchor="middle" class="donut-total">${esc(compact(total))}</text>
          <text x="${c}" y="${c + 16}" text-anchor="middle" class="donut-caption">total</text>
        </svg>
        <ul class="chart-legend">
          ${segs.map((s) => `<li data-i="${s.i}" data-tip="${esc(s.label)}&#10;${esc(format(s.value))} · ${(s.fraction * 100).toFixed(0)}%">
              <span class="swatch" style="background:${s.colourOf}"></span>
              <span class="legend-label">${esc(s.label)}</span>
              <span class="legend-value">${esc(format(s.value))}</span>
            </li>`).join('')}
        </ul>
      </div>`;
    remember(el, donut, rows, opts, el.clientWidth || 0);
    el.__chart.slices = slices;
    if (!still) {
      requestAnimationFrame(() => requestAnimationFrame(() => el.querySelectorAll('.donut-seg').forEach((g) => {
        g.style.strokeDasharray = `${g.dataset.dash} ${C}`;
        g.style.strokeDashoffset = g.dataset.off;
      })));
    }
  }

  /** Horizontal ranked bars — top products, departments, clerks. */
  function ranked(el, rows, { colour, format = money, limit = 10 } = {}) {
    colour = resolve(colour) || primary();
    const data = (rows || []).slice(0, limit);
    if (!data.length) return empty(el);

    const max = Math.max(...data.map((r) => Number(r.value) || 0), 1);
    el.innerHTML = `
      <div class="ranked">
        ${data.map((r, i) => {
          const v = Number(r.value) || 0;
          const pct = Math.round((v / max) * 100);
          return `
            <div class="ranked-row">
              <span class="ranked-rank">${i + 1}</span>
              <span class="ranked-label" title="${esc(r.label)}">${esc(r.label)}</span>
              <span class="ranked-track">
                <span class="ranked-fill" style="width:${pct}%;background:${r.colour || colour}"></span>
              </span>
              <span class="ranked-value">${esc(format(v))}</span>
              ${r.meta ? `<span class="ranked-meta">${esc(r.meta)}</span>` : ''}
            </div>`;
        }).join('')}
      </div>`;
  }

  /**
   * Headline figure with an optional comparison against the previous period.
   * The arrow direction is computed here rather than by the caller so "up"
   * always means the same thing.
   */
  function stat(el, { label, value, previous, format = money, hint }) {
    const now = Number(value) || 0;
    const before = Number(previous);
    let delta = '';

    if (Number.isFinite(before) && before > 0) {
      const change = ((now - before) / before) * 100;
      const up = change >= 0;
      delta = `<span class="stat-delta ${up ? 'up' : 'down'}">
        ${up ? '▲' : '▼'} ${Math.abs(change).toFixed(1)}%
      </span>`;
    }

    el.innerHTML = `
      <span class="stat-label">${esc(label)}</span>
      <span class="stat-value">${esc(format(now))}</span>
      ${delta}
      ${hint ? `<span class="stat-hint">${esc(hint)}</span>` : ''}`;
  }

  // `palette` is a function now, not an array. Nothing outside this file
  // read PALETTE, and a frozen copy handed out at load time would be the
  // wrong colours the moment the operator switched to Night.
  return { line, bar, donut, ranked, stat, money, compact, palette, esc };
})();
