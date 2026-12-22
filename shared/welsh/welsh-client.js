/*
 * Welsh for what a page's own scripts write after it has loaded: messages,
 * counters, forms filled from the server. CANONICAL COPY:
 * shared/welsh/welsh-client.js (see welsh.js, which translated the page itself
 * and serves this as /welsh.js, only on Welsh pages, with window.VESOPA_CY in
 * front of it). The scripts stay in English; nothing here runs in English.
 */
(function () {
  'use strict';
  var map = window.VESOPA_CY || {};
  var SKIPSEL = window.VESOPA_CY_SKIP || '';
  var exact = Object.create(null), done = Object.create(null), patterns = [];
  var norm = function (s) { return s.replace(/[\s\u00a0]+/g, ' ').trim(); };
  Object.keys(map).forEach(function (k) {
    var nk = norm(k), v = map[k];
    if (!v) return;
    done[norm(v)] = 1;
    if (!/\{\d+\}/.test(nk)) { exact[nk] = v; return; }
    if (!/[A-Za-z]/.test(nk.replace(/\{\d+\}/g, ''))) return;
    var lits = [''], order = [], ends = [];
    nk.split(/(\{\d+\})/).forEach(function (piece) {
      if (!/^\{\d+\}$/.test(piece)) { lits[lits.length - 1] += piece; return; }
      if (/[a-z]$/.test(lits[lits.length - 1])) ends.push(order.length + 1);
      order.push(piece.slice(1, -1)); lits.push('');
    });
    patterns.push({ lits: lits, order: order, ends: ends, to: v, dot: / · /.test(nk), w: nk.replace(/\{\d+\}/g, '').length });
  });
  patterns.sort(function (a, b) { return b.w - a.w; });

  // As match() in welsh.js: each fixed word after the last, never going back.
  function match(p, s) {
    var lits = p.lits, n = p.order.length, out = [s], at = lits[0].length;
    if (s.slice(0, at) !== lits[0]) return null;
    function plural(i, from) {
      var tries = ['s', 'es', ''];
      for (var k = 0; k < 3; k++) { var t = tries[k] + lits[i + 1]; if (s.substr(from, t.length) === t && (i + 1 < n || from + t.length === s.length)) return tries[k]; }
      return null;
    }
    for (var i = 0; i < n; i++) {
      var lit = lits[i + 1], v;
      if (p.ends.indexOf(i + 1) >= 0) { v = plural(i, at); if (v === null) return null; } else {
        var j;
        if (i === n - 1) j = s.slice(s.length - lit.length) === lit ? s.length - lit.length : -1;
        else { j = s.indexOf(lit, at); while (j >= 0 && p.ends.indexOf(i + 2) >= 0 && plural(i + 1, j + lit.length) === null) j = s.indexOf(lit, j + 1); }
        if (j < at) return null;
        v = s.slice(at, j);
      }
      var before = p.order.indexOf(p.order[i]);
      if (before < i && out[before + 1] !== v) return null;
      out.push(v); at += v.length + lit.length;
    }
    return out;
  }

  var MONTHS = { January: 'Ionawr', February: 'Chwefror', March: 'Mawrth', April: 'Ebrill', May: 'Mai', June: 'Mehefin', July: 'Gorffennaf', August: 'Awst', September: 'Medi', October: 'Hydref', November: 'Tachwedd', December: 'Rhagfyr', Jan: 'Ion', Feb: 'Chwef', Mar: 'Maw', Apr: 'Ebr', Jun: 'Meh', Jul: 'Gorff', Aug: 'Awst', Sep: 'Medi', Sept: 'Medi', Oct: 'Hyd', Nov: 'Tach', Dec: 'Rhag' };
  var DAYS = { Mon: 'Llun', Tue: 'Maw', Wed: 'Mer', Thu: 'Iau', Fri: 'Gwen', Sat: 'Sad', Sun: 'Sul', Monday: 'Dydd Llun', Tuesday: 'Dydd Mawrth', Wednesday: 'Dydd Mercher', Thursday: 'Dydd Iau', Friday: 'Dydd Gwener', Saturday: 'Dydd Sadwrn', Sunday: 'Dydd Sul' };
  var MRE = new RegExp('\\b(\\d{1,2}) (' + Object.keys(MONTHS).sort(function (a, b) { return b.length - a.length; }).join('|') + ')\\b(?=[ ,.]|$)', 'g');
  var DRE = new RegExp('\\b(' + Object.keys(DAYS).sort(function (a, b) { return b.length - a.length; }).join('|') + ')(?=,? \\d{1,2} )', 'g');
  function dates(s) {
    if (!/\d/.test(s)) return s;
    return s.replace(DRE, function (d) { return DAYS[d]; }).replace(MRE, function (_, d, m) { return d + ' ' + MONTHS[m]; });
  }

  // The same rule as welsh.js: a short pattern takes a number, a name or words it knows.
  function fits(p, m) {
    return p.order.every(function (_, i) {
      var v = m[i + 1];
      if (p.ends.indexOf(i + 1) >= 0) return true;
      if (p.ends.length && p.w < 24) return /^[\d.,]+$/.test(v);
      return p.w >= 12 || !v || /^[\d£€A-Z\u00c0-\u00de]/.test(v) || !!exact[norm(v)];
    });
  }

  function tr(s, piece) {
    if (!s || !/[A-Za-z]/.test(s)) return s;
    var n = norm(s), out = exact[n];
    // "Trial · due 3 March": a list on one line, unless the line is known as a whole.
    if (out === undefined && !piece && / · /.test(n) && !done[n]) {
      var whole = tr(n, true);
      out = whole !== n && patterns.some(function (p) { return p.dot && match(p, n); }) ? whole : n.split(' · ').map(function (x) { return tr(x, true); }).join(' · ');
    }
    if (out === undefined) {
      if (done[n]) return s;
      if (n.length < 1500) for (var i = 0; i < patterns.length; i++) {
        var p = patterns[i], m = match(p, n);
        if (m && fits(p, m)) {
          out = p.to.replace(/\{(\d+)\}/g, function (_, x) { var at = p.order.indexOf(x), v = at < 0 ? '' : m[at + 1]; return exact[norm(v)] || (v.length < 80 && v !== n ? tr(v, true) : v); });
          break;
        }
      }
    }
    if (out === undefined && / — /.test(n)) {
      var cut = n.indexOf(' — '), a = exact[n.slice(0, cut)], b = exact[n.slice(cut + 3)];
      if (a && b) out = a + ' — ' + b;
    }
    if (out === undefined) {
      // "2. Your venue": a numbered step.
      var step = /^(\d+\. )(.+)$/.exec(n);
      if (step && exact[step[2]]) out = step[1] + exact[step[2]];
    }
    if (out === undefined) out = dates(n);
    if (out === n) return s;
    return /^\s*/.exec(s)[0] + out + /\s*$/.exec(s)[0];
  }
  window.vesopaCy = function (s) { return tr(s); };

  var SKIP = { HEAD: 1, SCRIPT: 1, STYLE: 1, TEXTAREA: 1, CODE: 1, PRE: 1, NOSCRIPT: 1 };
  var ATTRS = ['placeholder', 'title', 'aria-label', 'alt', 'data-label', 'data-login', 'data-register'];
  function skipped(el) {
    for (var e = el; e && e.nodeType === 1; e = e.parentElement) {
      if (SKIP[e.nodeName] || e.isContentEditable || e.hasAttribute('data-no-tr')) return true;
    }
    return !!(SKIPSEL && el && el.closest && el.closest(SKIPSEL));
  }
  function text(n) {
    if (!n.nodeValue || !n.parentElement || skipped(n.parentElement)) return;
    var t = tr(n.nodeValue);
    if (t !== n.nodeValue) n.nodeValue = t;
  }
  function element(el) {
    for (var i = 0; i < ATTRS.length; i++) {
      var v = el.getAttribute(ATTRS[i]);
      if (v) { var t = tr(v); if (t !== v) el.setAttribute(ATTRS[i], t); }
    }
  }
  function walk(root) {
    if (root.nodeType === 3) return text(root);
    if (root.nodeType !== 1 || skipped(root)) return;
    element(root);
    var w = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, null), n;
    while ((n = w.nextNode())) { if (n.nodeType === 3) text(n); else if (!skipped(n)) element(n); }
  }
  var pending = new Set(), queued = false;
  function queue(n) {
    pending.add(n);
    if (queued) return;
    queued = true;
    // Before the browser paints, so English is never seen first.
    Promise.resolve().then(function () {
      queued = false;
      var list = Array.from(pending); pending.clear();
      list.forEach(function (x) { if (x.isConnected) walk(x); });
      // The browser tab, when a script renames it.
      var t = tr(document.title); if (t !== document.title) document.title = t;
    });
  }
  function start() {
    walk(document.body);
    // The whole document: auth.vesopa.com puts a new page in without loading one.
    new MutationObserver(function (ms) {
      ms.forEach(function (m) {
        if (m.type === 'childList') m.addedNodes.forEach(queue); else queue(m.target);
      });
    }).observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ATTRS });
  }
  if (document.body) start(); else document.addEventListener('DOMContentLoaded', start);

  ['alert', 'confirm', 'prompt'].forEach(function (name) {
    var orig = window[name];
    window[name] = function () {
      var a = Array.prototype.slice.call(arguments);
      if (typeof a[0] === 'string') a[0] = tr(a[0]);
      return orig.apply(window, a);
    };
  });
  // A form's own "required" bubble comes from the browser, in the browser's language.
})();
