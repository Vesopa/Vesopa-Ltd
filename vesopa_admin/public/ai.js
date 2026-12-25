/*
 * admin.vesopa.com/ai: Vesopa AI for the owner of Vesopa (owner, 2026-11-21).
 *
 * Draws what the back office works out (vesopa_server/src/owner_ai.js) through
 * this console's own routes (/ai/api/*): the briefing, questions in plain
 * words with follow-ups, and four overviews (takings, income, devices,
 * sign-ups). Everything the server sends is escaped before it is shown.
 * Questions asked are kept in this browser only.
 */
(function () {
  'use strict';

  var app = document.getElementById('ai-app');
  if (!app) return;
  var CSRF = (document.querySelector('meta[name="csrf"]') || {}).content || '';
  var ME = app.dataset.me || 'you';
  var keep = {
    get: function (k) { try { return JSON.parse(localStorage.getItem('vesopa-ai-' + k) || 'null'); } catch (e) { return null; } },
    set: function (k, v) { try { localStorage.setItem('vesopa-ai-' + k, JSON.stringify(v)); } catch (e) { /* convenience only */ } },
  };

  // ---- helpers ----------------------------------------------------------------

  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function commas(n) { return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ','); }
  // A minus sign, not a hyphen, so a figure is never split from its sign.
  function money(minor) {
    var n = Math.round(Number(minor) || 0);
    var a = Math.abs(n);
    return (n < 0 ? '−' : '') + '£' + commas(Math.floor(a / 100)) + '.' + String(a % 100).padStart(2, '0');
  }
  function num(v) {
    var n = Number(v);
    var a = Math.abs(n);
    return (n < 0 ? '−' : '') + (a === Math.round(a) ? commas(Math.round(a)) : a.toFixed(1));
  }
  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  var YEAR = new Date().getFullYear();
  /**
   * The server's words, safe to show and easier to read: 2026-10-16 is said as
   * 16 Oct 2026, 1107 sales as 1,107 sales, and money never breaks over a line.
   */
  function say(s) {
    return esc(s)
      .replace(/\b(\d{4})-(\d\d)-(\d\d)(?:[ T](\d\d:\d\d)(?::\d\d)?)?\b/g, function (all, y, m, d, t) {
        if (!MONTHS[m - 1]) return all;
        return '<span class="nb">' + Number(d) + ' ' + MONTHS[m - 1] + (t && Number(y) === YEAR ? '' : ' ' + y) + (t ? ', ' + t : '') + '</span>';
      })
      .replace(/\b\d{4,}(?= (?:sales?|bills?|card payments?|devices?|venues?)\b)/g, commas)
      .replace(/[-+]?£\d[\d,]*(?:\.\d\d)?/g, function (m) { return '<span class="nb">' + m.replace('-', '−') + '</span>'; });
  }
  // "gift card" is "Gift card"; a name somebody typed is left as it is.
  function cap(s) { s = String(s == null ? '' : s); return /^[a-z][a-z ]*$/.test(s) ? s.charAt(0).toUpperCase() + s.slice(1) : s; }
  function fmt(v, kind) {
    if (v == null || v === '') return '–';
    if (typeof v !== 'number') return say(cap(v));
    if (kind === 'money') return money(v);
    if (kind === 'pct') return num(v) + '%';
    if (kind === 'days') return num(v) + ' d';
    return num(v);
  }
  function lc(s) { s = String(s || ''); return s ? s.charAt(0).toLowerCase() + s.slice(1) : s; }


  function api(method, path, body) {
    var headers = { Accept: 'application/json' };
    if (body) { headers['Content-Type'] = 'application/json'; headers['X-CSRF-Token'] = CSRF; }
    return fetch(path, { method: method, headers: headers, credentials: 'same-origin', body: body ? JSON.stringify(body) : undefined })
      .catch(function () { throw new Error('No connection. Check your internet and try again.'); })
      .then(function (r) {
        if (r.redirected && /\/signin/.test(r.url)) { location.href = '/signin'; throw new Error('Signed out.'); }
        return r.json().catch(function () { return {}; }).then(function (j) {
          if (!r.ok) throw new Error(j.error || ('admin.vesopa.com answered ' + r.status + '.'));
          return j;
        });
      });
  }

  var state = {
    tab: 'briefing',
    busy: false,
    chat: keep.get('chat:' + ME) || [],
    cache: {},
    periods: { takings: 'today', income: 'this_month', devices: 'today', signups: 'this_month' },
  };

  // ---- drawing an answer ------------------------------------------------------------

  function maps(x) { return Array.isArray(x) ? x : []; }

  function kpis(items) {
    items = maps(items);
    return '<dl class="ai-kpis' + (items.length === 4 ? ' four' : '') + '">' + items.map(function (k) {
      var ch = k.change_pct;
      var c = '';
      if (ch != null) {
        var same = num(Math.abs(ch)) === '0';
        var good = same ? null : ((ch > 0) === ((k.good_when || 'up') === 'up'));
        c = '<dd class="ai-ch ' + (good == null ? 'flat' : good ? 'good' : 'bad') + '">'
          + (same ? 'No change' : (ch > 0 ? 'Up ' : 'Down ') + num(Math.abs(ch)) + (k.kind === 'pct' ? ' points' : '%')) + '</dd>';
      }
      return '<div><dt>' + esc(k.label) + '</dt><dd class="v">' + fmt(k.value, k.kind) + '</dd>' + c + '</div>';
    }).join('') + '</dl>';
  }

  // The page's security policy refuses style="" in what is written here, so a
  // bar carries its size as data and size() sets it once the bar is on the page.
  function size(root) {
    [['h', 'height'], ['w', 'width'], ['l', 'left'], ['b', 'bottom']].forEach(function (p) {
      root.querySelectorAll('[data-' + p[0] + ']').forEach(function (el) { el.style[p[1]] = el.getAttribute('data-' + p[0]) + '%'; });
    });
  }
  function part(v, top) { return (Math.max(0, Math.abs(v || 0) / top) * 100).toFixed(2); }

  /** The scale at a chart's side: round steps from nothing to above the tallest. */
  function scale(top) {
    var ten = Math.pow(10, Math.floor(Math.log(top) / Math.LN10));
    var step = [0.2, 0.25, 0.5, 1, 2, 2.5, 5].map(function (s) { return s * ten; }).filter(function (s) { return top / s <= 5; })[0] || ten;
    var out = [];
    for (var v = 0; v < top + step; v += step) out.push(v);
    return out;
  }

  /** Takings hour by hour or day by day: upright bars along the time. */
  function columns(card, items, kind, hourly) {
    var name = function (i) { return hourly ? i.label + ':00' : String(i.label); };
    var said = function (i) { return name(i) + ', ' + fmt(i.value || 0, kind) + (i.compare ? ', was ' + fmt(i.compare, kind) : ''); };
    var best = items.reduce(function (b, i) { return (i.value || 0) > (b.value || 0) ? i : b; }, items[0]);
    var ticks = scale(items.reduce(function (m, i) { return Math.max(m, i.value || 0, i.compare || 0); }, 0) || 1);
    var top = ticks[ticks.length - 1];
    var nth = items.length > 16 ? Math.ceil(items.length / 8) : 1;
    var rest = '<b>' + (hourly ? 'Busiest ' : 'Best day ') + esc(name(best)) + '</b> ' + fmt(best.value || 0, kind);
    return '<div class="ai-chart"><p class="ai-point" data-rest="' + esc(rest) + '">' + rest + '</p>'
      + '<div class="ai-plot" role="img" aria-label="' + esc((card.title || 'Takings') + ': ' + items.map(said).join('; ')) + '">'
      + '<div class="area">' + ticks.map(function (t) { return '<span class="tick" data-b="' + part(t, top) + '"><em>' + (kind === 'money' ? money(t).replace(/\.00$/, '') : num(t)) + '</em></span>'; }).join('')
      + '<div class="cols">' + items.map(function (i, n) {
        return '<div class="col" data-say="' + esc('<b>' + esc(name(i)) + '</b> ' + fmt(i.value || 0, kind) + (i.compare ? ' (was ' + fmt(i.compare, kind) + ')' : '')) + '">'
          + '<i class="' + (i === best ? 'best' : '') + '" data-h="' + part(i.value, top) + '"></i>'
          + (i.compare ? '<i class="was" data-b="' + part(i.compare, top) + '"></i>' : '')
          + (n % nth === 0 ? '<em>' + esc(i.label) + '</em>' : '') + '</div>';
      }).join('') + '</div></div></div></div>';
  }

  /** Longest first: a name, its figure and a bar, with a mark where it was before. */
  function ranks(card, items, kind) {
    var top = items.reduce(function (m, i) { return Math.max(m, Math.abs(i.value || 0), Math.abs(i.compare || 0)); }, 0) || 1;
    var of = /^all$/i.test(card.compare_label || '') ? 'of ' : 'was ';
    return '<ol class="ai-ranks' + (card.signed ? ' signed' : '') + '">' + items.map(function (i) {
      var v = i.value || 0;
      var bar = card.signed
        ? '<i class="' + (v < 0 ? 'neg' : '') + '" data-l="' + (v < 0 ? 50 - part(v, top) / 2 : 50) + '" data-w="' + part(v, top) / 2 + '"></i>'
        : '<i data-w="' + part(v, top) + '"></i>' + (i.compare ? '<i class="was" data-l="' + part(i.compare, top) + '"></i>' : '');
      return '<li><span class="name">' + say(cap(i.label)) + '</span><b class="val">' + (card.signed && v > 0 ? '+' : '') + fmt(v, kind) + '</b>'
        + '<span class="ai-track">' + bar + '</span>'
        + (i.compare ? '<small class="was-said">' + of + fmt(i.compare, kind) + '</small>' : '') + '</li>';
    }).join('') + '</ol>';
  }

  function bars(card) {
    var items = maps(card.items);
    if (!items.length) return '<p class="muted">Nothing in this period yet.</p>';
    var kind = card.kind || 'money';
    var every = function (re) { return items.length > 1 && items.every(function (i) { return re.test(String(i.label)); }); };
    var hourly = every(/^\d\d$/);
    var daily = every(/^(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d{1,2}$/);
    var legend = items.some(function (i) { return i.compare; })
      ? '<p class="ai-legend"><span>This period</span><span class="was">' + esc(card.compare_label || 'Before') + '</span></p>' : '';
    if (/^all$/i.test(card.compare_label || '')) legend = '';
    return (hourly || daily ? columns(card, items, kind, hourly) : ranks(card, items, kind)) + legend;
  }

  function drivers(card) {
    var row = function (label, detail, v, total) {
      return '<li class="' + (total ? 'total' : '') + '"><span><b>' + say(label) + '</b>' + (detail ? '<small>' + say(detail) + '</small>' : '')
        + '</span><b class="amt">' + (v > 0 ? '+' : '') + money(v) + '</b></li>';
    };
    return '<ul class="ai-drivers">' + maps(card.items).map(function (i) { return row(i.label, i.detail, i.value_minor || 0); }).join('') + row('Difference', '', card.total_minor || 0, true) + '</ul>';
  }

  /** A table that folds on a phone (admin.css). Past `limit` the rest is one press away. */
  function table(columns, rows, limit) {
    rows = maps(rows);
    columns = maps(columns);
    if (!rows.length) return '<p class="muted">Nothing to show for this period.</p>';
    var figure = function (c) { return c.kind && c.kind !== 'text'; };
    var over = limit && rows.length > limit ? rows.length - limit : 0;
    return '<div class="scroll"><table class="list fold ai-table"><thead><tr>' + columns.map(function (c) { return '<th' + (figure(c) ? ' class="num"' : '') + '>' + esc(c.label) + '</th>'; }).join('')
      + '</tr></thead><tbody>' + rows.map(function (r, n) {
        return '<tr' + (over && n >= limit ? ' class="over" hidden' : '') + '>' + columns.map(function (c, i) {
          return i === 0 ? '<td class="name"><b>' + fmt(r[c.key], c.kind) + '</b></td>'
            : '<td' + (figure(c) ? ' class="num"' : '') + ' data-label="' + esc(c.label) + '">' + fmt(r[c.key], c.kind) + '</td>';
        }).join('') + '</tr>';
      }).join('') + '</tbody></table></div>'
      + (over ? '<button type="button" class="btn small ai-more" data-act="more">Show ' + over + ' more</button>' : '');
  }

  function alerts(items) {
    return '<ul class="ai-alerts">' + maps(items).map(function (a) {
      return '<li><span class="dot ' + (a.tone === 'bad' ? 'red' : a.tone === 'good' ? 'green' : 'amber') + '"></span><span><b>' + say(a.title) + '</b><small>' + say(a.detail || '') + '</small></span></li>';
    }).join('') + '</ul>';
  }

  function steps(items) {
    return '<ol class="ai-steps">' + maps(items).map(function (n) {
      return '<li><span><b>' + say(n.title) + '</b><small>' + say(n.why || '') + '</small></span></li>';
    }).join('') + '</ol>';
  }

  function points(why) {
    return maps(why).length ? '<ul class="ai-why">' + why.map(function (w) { return '<li>' + say(String(w).replace(/^[a-z]+(?=:)/, cap)) + '</li>'; }).join('') + '</ul>' : '';
  }

  function chips(asks) {
    return '<div class="ai-chips">' + asks.map(function (q) { return '<button type="button" class="chip" data-ask="' + esc(q) + '">' + esc(q) + '</button>'; }).join('') + '</div>';
  }

  function card(c, compact) {
    if (c.type === 'kpis') return kpis(c.items);
    var body = c.type === 'bars' ? bars(c) : c.type === 'drivers' ? drivers(c) : c.type === 'table' ? table(c.columns, c.rows, compact ? 8 : 0) : c.type === 'alerts' ? alerts(c.items) : '';
    return '<section class="ai-part"><h3>' + esc(c.title || (c.type === 'alerts' ? 'Needs attention' : '')) + '</h3>' + body + '</section>';
  }

  /** What the figures cover: the period, what it is held against, and how fresh they are. */
  function covers(m) {
    if (!m || !m.period) return '';
    var fresh = m.freshness || {};
    return [
      say(m.period.label) + (m.compare ? ', against ' + say(lc(m.compare.label)) : ''),
      esc((m.site || {}).label || ''),
      fresh.last_sale_at ? 'Latest sale received ' + say(String(fresh.last_sale_at).slice(0, 16)) + ', worked out at ' + esc(String(fresh.computed_at || '').slice(11, 16)) : 'No sales recorded yet',
    ].filter(Boolean).map(function (s) { return '<span>' + s + '</span>'; }).join(' ');
  }

  function meta(m, note, said) {
    if (!m || !m.period) return '';
    var fresh = m.freshness || {};
    var defs = maps(m.definitions);
    var rec = m.records || {};
    return '<div class="ai-meta">' + (said ? '' : '<p class="ai-covers">' + covers(m) + '</p>')
      + (note ? '<p>' + say(note) + '</p>' : '')
      + '<div class="acts">' + (rec.source ? '<button type="button" class="btn small" data-records="' + esc(rec.source) + '" data-period="' + esc(rec.period || 'today') + '" data-site="' + (rec.site == null ? '' : esc(rec.site)) + '">View data</button>' : '')
      + (defs.length ? '<details class="help"><summary>How this is worked out</summary>' + defs.map(function (d) { return '<p>' + esc(d) + '</p>'; }).join('')
        + (fresh.note ? '<p>' + esc(fresh.note) + '</p>' : '') + '<p>Every figure is calculated by the Vesopa server from your EPOS records. Vesopa AI only explains it and never changes anything.</p></details>' : '')
      + '</div></div>';
  }

  /**
   * One answer: what it says, its figures and first chart beside it, a second
   * chart under the words, and anything wide or further along the foot.
   */
  function answer(a, opts) {
    opts = opts || {};
    var ai = a.ai || null;
    var next = maps(ai ? ai.next : a.next);
    var all = maps(a.cards);
    var figures = all.filter(function (c) { return c.type === 'kpis'; });
    var rest = all.filter(function (c) { return c.type !== 'kpis'; });
    var wide = function (c) { return c.type === 'table' && maps(c.columns).length > 4; };
    var beside = rest.filter(function (c) { return !wide(c); });
    var foot = beside.slice(2).concat(rest.filter(wide));
    var draw = function (list) { return list.map(function (c) { return card(c, opts.compact); }).join(''); };
    var h = '<div class="ai-answer"><div class="lead-in">' + (a.title ? '<h2>' + esc(a.title) + '</h2>' : '')
      + (ai ? '<p class="ai-say">' + say(ai.answer) + '</p><p class="muted">' + say(a.headline) + '</p>' : '<p class="ai-say">' + say(a.headline) + '</p>')
      + points(ai ? ai.why : a.why)
      + (next.length ? '<section class="ai-part"><h3>What you could do next</h3>' + steps(next) + '</section>' : '') + '</div>';
    if (figures.length || beside.length) h += '<div class="beside">' + draw(figures) + draw(beside.slice(0, 1)) + '</div>';
    if (beside.length > 1) h += '<div class="under">' + draw(beside.slice(1, 2)) + '</div>';
    if (foot.length) h += '<div class="foot">' + draw(foot) + '</div>';
    return h + '</div>' + meta(a.meta, a.ai_note, opts.said)
      + (opts.followUps && maps(a.follow_ups).length ? '<div class="ai-follow"><h3>Ask next</h3>' + chips(a.follow_ups) + '</div>' : '');
  }


  /**
   * An answer's two halves, evened out once they are on the page: a second chart
   * goes along the foot when under the words it would leave the other half empty,
   * and a long list of bars standing alone at the right takes the full width.
   */
  function balance() {
    app.querySelectorAll('.ai-answer').forEach(function (el) {
      el.classList.remove('under-wide', 'beside-wide');
      if (getComputedStyle(el).gridTemplateColumns.split(' ').length < 2) return;
      var tall = function (name) {
        var half = el.querySelector(':scope > .' + name);
        return half ? half.lastElementChild.getBoundingClientRect().bottom - half.getBoundingClientRect().top : 0;
      };
      var words = tall('lead-in');
      var under = tall('under');
      var beside = tall('beside');
      if (under && Math.abs(words - beside) + 60 < Math.abs(words + 24 + under - beside)) el.classList.add('under-wide');
      if (!under && beside - words > 200 && el.querySelector(':scope > .beside > .ai-part:only-child > .ai-ranks')) el.classList.add('beside-wide');
    });
  }
  var later;
  window.addEventListener('resize', function () { clearTimeout(later); later = setTimeout(balance, 120); });

  // ---- the views ---------------------------------------------------------------------

  var TABS = [['briefing', 'Briefing'], ['ask', 'Ask'], ['takings', 'Takings'], ['income', 'Income'], ['devices', 'Devices'], ['signups', 'Sign-ups']];
  var INTENTS = { takings: ['summary', 'why_change', 'venues'], income: ['revenue', 'licences'], devices: ['devices'], signups: ['signups', 'payments'] };
  var PERIODS = [['today', 'Today'], ['yesterday', 'Yesterday'], ['this_week', 'This week'], ['last_week', 'Last week'], ['this_month', 'This month'], ['last_month', 'Last month'], ['last_30_days', '30 days']];

  function loading(label) { return '<p class="ai-wait"><span class="ai-spin"></span>' + esc(label || 'Working it out from Vesopa\'s figures…') + '</p>'; }

  function failed(message, key) {
    return '<section class="card away"><h2>Vesopa AI did not answer</h2><p class="muted">' + esc(message) + '</p><button type="button" class="btn primary" data-act="again" data-key="' + esc(key) + '">Try again</button></section>';
  }

  function tabs() {
    return '<div class="tabs ai-tabs" role="tablist" aria-label="Vesopa AI">' + TABS.map(function (t) {
      var on = state.tab === t[0];
      return '<button type="button" role="tab" id="ai-tab-' + t[0] + '" data-tab="' + t[0] + '" aria-controls="ai-panel" aria-selected="' + on + '"' + (on ? '' : ' tabindex="-1"') + '>' + esc(t[1]) + '</button>';
    }).join('') + '</div>';
  }

  function briefingView() {
    var b = state.cache.briefing;
    if (!b) { loadBriefing(); return loading('Reading every venue\'s figures…'); }
    if (b.error) return failed(b.error, 'briefing');
    var ai = b.ai;
    var t = b.today || {};
    var inc = b.income || {};
    var box = function (title, sub, body) { return '<section class="card"><h2>' + esc(title) + '</h2><p class="sub">' + say(sub) + '</p>' + body + '</section>'; };
    return '<section class="card ai-brief"><h2>' + esc(b.greeting) + ', ' + esc(b.name) + '</h2>'
      + '<p class="ai-say">' + say(ai ? ai.answer : b.headline) + '</p>'
      + points(ai ? ai.why : [])
      + chips(['Who owes us money?', 'Which venues are doing best this week?', 'What should I focus on this week?']) + '</section>'
      + '<div class="ai-grid">'
      + box('Every venue today', 'Against ' + lc(t.compare), maps(t.cards).map(function (c) { return c.type === 'kpis' ? kpis(c.items) : bars(c); }).join(''))
      + (maps(b.alerts).length ? box('Needs you', 'Last 7 days, invoices and devices', alerts(b.alerts)) : '')
      + box('What you could do', 'From the figures above', maps(b.actions).length ? steps(b.actions) : '<p>Nothing stands out: takings, payments and devices look steady.</p>')
      + box('Vesopa income', 'Subscriptions and invoices', maps(inc.cards).map(function (c) { return c.type === 'kpis' ? kpis(c.items) : ''; }).join('')
        + '<p>' + say(inc.headline) + '</p><p class="muted">' + say((b.signups || {}).headline || '') + '</p>')
      + '</div>' + meta(b.meta, b.ai_note);
  }

  var SUGGESTIONS = ['How much did all venues take today?', 'Which venues are doing best this week?', 'Why did takings change this week?', 'How much is Vesopa earning each month?', 'Who owes us money?', 'Which venues have devices offline?', 'How many new venues signed up this month?', 'What should I focus on this week?'];

  function askView() {
    var h = '<div class="ai-chat">';
    if (!state.chat.length) {
      h += '<section class="card ai-hero"><h2>Ask about the business</h2><p class="muted">Answers come from every venue\'s figures and Vesopa\'s own billing, with the charts and the records behind them.</p>' + chips(SUGGESTIONS) + '</section>';
    }
    state.chat.forEach(function (t, i) {
      var last = i === state.chat.length - 1;
      h += '<div class="ai-turn"><p class="ai-q">' + esc(t.q) + '</p>'
        + (t.pending ? loading() : t.error ? '<p class="flash bad">' + esc(t.error) + '</p>' : '<section class="card">' + answer(t.a, { followUps: last && !state.busy }) + '</section>') + '</div>';
    });
    h += '</div><div class="ai-askbar"><form data-act="ask"><input id="ai-question" name="q" autocomplete="off" enterkeyhint="send" placeholder="Ask about the business…" aria-label="Your question"' + (state.busy ? ' disabled' : '') + '>'
      + '<button class="btn primary" type="submit"' + (state.busy ? ' disabled' : '') + '>Ask</button></form>'
      + (state.chat.length ? '<p class="ai-kept"><button type="button" class="link" data-act="clear">Clear conversation</button><span>Kept in this browser only</span></p>' : '') + '</div>';
    return h;
  }

  function overview(tab) {
    var key = tab + ':' + state.periods[tab];
    var got = state.cache[key];
    var h = '';
    if (tab !== 'devices') {
      h += '<div class="ai-periods chips">' + PERIODS.map(function (p) {
        return '<button type="button" class="chip" data-period="' + p[0] + '" aria-pressed="' + (state.periods[tab] === p[0]) + '">' + p[1] + '</button>';
      }).join('') + '</div><label class="ai-pick">Period <select data-pick>' + PERIODS.map(function (p) {
        return '<option value="' + p[0] + '"' + (state.periods[tab] === p[0] ? ' selected' : '') + '>' + p[1] + '</option>';
      }).join('') + '</select></label>';
    }
    if (!got) { loadOverview(tab, key); return h + loading(); }
    if (got.error) return h + failed(got.error, key);
    // Said once at the top when every answer covers the same time.
    var spans = got.map(function (a) { var m = a.meta || {}; return ((m.period || {}).label || '') + '|' + ((m.compare || {}).label || '') + '|' + ((m.site || {}).label || ''); });
    var said = spans.every(function (s) { return s === spans[0] && s !== '||'; });
    return h + (said ? '<p class="ai-covers">' + covers(got[0].meta) + '</p>' : '')
      + got.map(function (a) { return '<section class="card">' + answer(a, { compact: true, said: said }) + '</section>'; }).join('');
  }

  function render() {
    // Drawn afresh each time: whoever was typing, or had just pressed a tab, stays where they were.
    var at = document.activeElement;
    var back = !at || !app.contains(at) ? null : at.id === 'ai-question' ? '#ai-question' : at.dataset.tab ? '[data-tab="' + at.dataset.tab + '"]'
      : at.dataset.period && !at.dataset.records ? '.ai-periods [data-period="' + at.dataset.period + '"]' : at.hasAttribute('data-pick') ? '[data-pick]' : null;
    var typed = (document.getElementById('ai-question') || {}).value || '';
    var view = state.tab === 'briefing' ? briefingView() : state.tab === 'ask' ? askView() : overview(state.tab);
    app.innerHTML = tabs() + '<div role="tabpanel" id="ai-panel" aria-labelledby="ai-tab-' + state.tab + '">' + view + '</div>';
    size(app);
    balance();
    var q = document.getElementById('ai-question');
    if (q) q.value = typed;
    var to = back && app.querySelector(back);
    if (to) to.focus({ preventScroll: true });
  }

  // ---- loading ---------------------------------------------------------------------

  function loadBriefing() {
    if (state.loadingBriefing) return;
    state.loadingBriefing = true;
    api('GET', '/ai/api/briefing').then(function (b) { state.cache.briefing = b; }, function (e) { state.cache.briefing = { error: e.message }; })
      .then(function () { state.loadingBriefing = false; render(); });
  }

  function loadOverview(tab, key) {
    if (state.cache['loading:' + key]) return;
    state.cache['loading:' + key] = true;
    Promise.all(INTENTS[tab].map(function (intent) {
      return api('POST', '/ai/api/ask', { intent: intent, period: state.periods[tab], words: false });
    })).then(function (all) { state.cache[key] = all; }, function (e) { state.cache[key] = { error: e.message }; })
      .then(function () { delete state.cache['loading:' + key]; render(); });
  }

  function previous() {
    for (var i = state.chat.length - 1; i >= 0; i--) {
      var a = state.chat[i].a;
      if (!a) continue;
      if (!a.intent || a.intent === 'unknown') return null;
      return { intent: a.intent, period: a.meta && a.meta.period ? a.meta.period.key : null };
    }
    return null;
  }

  function ask(q) {
    q = String(q || '').trim();
    if (!q || state.busy) return;
    state.tab = 'ask';
    var turn = { q: q, pending: true };
    var prev = previous();
    state.chat.push(turn);
    state.busy = true;
    var box = document.getElementById('ai-question');
    if (box) box.value = '';
    render();
    toQuestion();
    api('POST', '/ai/api/ask', { question: q, previous: prev || undefined })
      .then(function (a) { turn.a = a; }, function (e) { turn.error = e.message; })
      .then(function () {
        turn.pending = false;
        state.busy = false;
        state.chat = state.chat.slice(-30);
        keep.set('chat:' + ME, state.chat.filter(function (t) { return !t.pending; }));
        render();
        toQuestion();
      });
  }

  /** The last question at the top of the screen, so its answer is read from its first line. */
  function toQuestion() {
    var turns = app.querySelectorAll('.ai-turn');
    if (turns.length) turns[turns.length - 1].scrollIntoView({ block: 'start' });
  }

  function showRecords(source, period) {
    var dlg = document.getElementById('records');
    var body = document.getElementById('records-body');
    document.getElementById('records-title').textContent = 'Supporting data';
    document.getElementById('records-sub').textContent = '';
    body.innerHTML = loading('Loading the records…');
    if (dlg.showModal) dlg.showModal(); else dlg.setAttribute('open', '');
    api('GET', '/ai/api/records?source=' + encodeURIComponent(source) + '&period=' + encodeURIComponent(period))
      .then(function (d) {
        document.getElementById('records-title').textContent = d.title || 'Supporting data';
        document.getElementById('records-sub').textContent = ((d.period || {}).label || '') + ' · ' + ((d.site || {}).label || '');
        body.innerHTML = table(d.columns, d.rows) + (d.note ? '<p class="muted">' + say(d.note) + '</p>' : '');
      }, function (e) { body.innerHTML = '<p class="flash bad">' + esc(e.message) + '</p>'; });
  }

  // ---- what people press -------------------------------------------------------------

  document.addEventListener('click', function (ev) {
    var dlg = document.getElementById('records');
    var shut = function () { if (dlg.close) dlg.close(); else dlg.removeAttribute('open'); };
    if (ev.target === dlg) return shut(); // the dimmed page round the box
    var el = ev.target.closest('button');
    if (!el || !app.parentNode.parentNode.contains(el)) return;
    if (el.hasAttribute('data-close') && dlg.contains(el)) return shut();
    if (el.dataset.act === 'clear') { state.chat = []; keep.set('chat:' + ME, []); return render(); }
    if (el.dataset.act === 'again') { delete state.cache[el.dataset.key]; return render(); }
    if (el.dataset.act === 'more') { el.previousElementSibling.querySelectorAll('tr.over').forEach(function (r) { r.hidden = false; }); el.remove(); return; }
    if (el.dataset.tab) { state.tab = el.dataset.tab; return render(); }
    if (el.dataset.ask) return ask(el.dataset.ask);
    if (el.dataset.records) return showRecords(el.dataset.records, el.dataset.period);
    if (el.dataset.period) { state.periods[state.tab] = el.dataset.period; return render(); }
  });

  // The tabs with the arrow keys, Home and End.
  app.addEventListener('keydown', function (ev) {
    if (!ev.target.dataset || !ev.target.dataset.tab || ev.altKey || ev.ctrlKey || ev.metaKey) return;
    var at = TABS.findIndex(function (t) { return t[0] === ev.target.dataset.tab; });
    var to = { ArrowRight: at + 1, ArrowLeft: at - 1, Home: 0, End: TABS.length - 1 }[ev.key];
    if (to == null) return;
    ev.preventDefault();
    state.tab = TABS[(to + TABS.length) % TABS.length][0];
    render();
    app.querySelector('[data-tab="' + state.tab + '"]').focus();
  });

  // The period as one list on a phone.
  document.addEventListener('change', function (ev) {
    if (ev.target.hasAttribute('data-pick')) { state.periods[state.tab] = ev.target.value; render(); }
  });

  // A bar under the pointer, or tapped, says its own figure above the chart.
  document.addEventListener('pointerover', function (ev) {
    var col = ev.target.closest && ev.target.closest('.ai-plot .col');
    document.querySelectorAll('.ai-plot .col.at').forEach(function (c) { if (c !== col) c.classList.remove('at'); });
    if (!col) {
      if (ev.pointerType !== 'touch') document.querySelectorAll('.ai-point[data-rest]').forEach(function (p) { if (p.classList.contains('at')) { p.innerHTML = p.dataset.rest; p.classList.remove('at'); } });
      return;
    }
    col.classList.add('at');
    var point = col.closest('.ai-chart').querySelector('.ai-point');
    point.innerHTML = col.dataset.say;
    point.classList.add('at');
  });

  document.addEventListener('submit', function (ev) {
    var f = ev.target;
    if (f.dataset.act !== 'ask') return;
    ev.preventDefault();
    ask(f.elements.q.value);
  });

  render();
})();
