/*
 * Welsh for the back office (owner, 2026-12-20: "Welsh language for ... Vesopa
 * back office"). Loaded first, before any other script.
 *
 * THE ENGLISH IS THE KEY, as in vesopa_hosting/src/i18n: public/i18n/cy.json
 * maps each English string, exactly as the page writes it, to its Welsh. This
 * file swaps them in the page as it is drawn and as it changes (a
 * MutationObserver), so app.js and v2.js stay in English and every page,
 * dialog and toast is covered without touching them. "{n}" in a key stands for
 * a number or a name the page fills in ("{n} items" -> "{n} eitem").
 *
 * Which language: this browser's own choice (More > This device > Language,
 * localStorage vesopa.lang), else the venue's (More > Venue language, saved by
 * src/venue_language.js and remembered here as vesopa.venueLang), else English.
 * An element with data-no-tr, or inside one, is never translated.
 */
(function () {
  'use strict';
  var LS = { mine: 'vesopa.lang', venue: 'vesopa.venueLang' };
  function read(k) { try { return localStorage.getItem(k) || ''; } catch (e) { return ''; } }
  function write(k, v) { try { if (v) localStorage.setItem(k, v); else localStorage.removeItem(k); } catch (e) { /* private mode */ } }
  var ok = { en: 1, cy: 1 };
  var mine = ok[read(LS.mine)] ? read(LS.mine) : '';
  var venue = ok[read(LS.venue)] ? read(LS.venue) : '';
  var lang = mine || venue || 'en';

  var api = window.vesopaLang = {
    current: function () { return lang; },
    mine: function () { return mine; },
    venue: function () { return venue || 'en'; },
    /** This browser's language: 'en', 'cy', or '' to follow the venue. */
    setMine: function (l) { write(LS.mine, ok[l] ? l : ''); location.reload(); },
    /** The venue's language as the server has it; reloads if it changes what this browser shows. */
    noteVenue: function (l) {
      if (!ok[l] || l === venue) return;
      write(LS.venue, l);
      var was = lang; venue = l; lang = mine || venue;
      if (lang !== was) location.reload();
    },
    t: function (s) { return s; },
  };

  // Learn the venue's language once signed in (no token, no request).
  function askVenue() {
    var token = read('vesopa_token');
    if (!token) { try { token = sessionStorage.getItem('vesopa_token') || ''; } catch (e) { token = ''; } }
    if (!token) return;
    fetch('/api/venue/language', { credentials: 'same-origin', headers: token ? { Authorization: 'Bearer ' + token } : {} })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (j) { if (j && j.language) api.noteVenue(j.language); })
      .catch(function () {});
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', function () { setTimeout(askVenue, 1500); });
  else setTimeout(askVenue, 1500);

  if (lang !== 'cy') return;
  document.documentElement.lang = 'cy';

  var dict = {};
  try {
    var x = new XMLHttpRequest();
    x.open('GET', '/i18n/cy.json?v=1', false);
    x.send();
    if (x.status === 200) dict = JSON.parse(x.responseText);
  } catch (e) { return; }

  var exact = Object.create(null);
  var patterns = [];
  var norm = function (s) { return s.replace(/\s+/g, ' ').trim(); };
  var esc = function (s) { return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); };
  Object.keys(dict).forEach(function (k) {
    var v = dict[k];
    if (typeof v !== 'string' || !v) return;
    var nk = norm(k);
    if (nk.indexOf('{n}') >= 0) {
      var parts = nk.split('{n}');
      if (!parts.join('').replace(/[^A-Za-z]/g, '')) return;
      patterns.push({ re: new RegExp('^' + parts.map(esc).join('(.*?)') + '$'), to: v });
    } else {
      exact[nk] = v;
    }
  });
  // Longest first, so "{n} items in stock" wins over "{n} items".
  patterns.sort(function (a, b) { return b.re.source.length - a.re.source.length; });
  var done = new Set();
  Object.keys(exact).forEach(function (k) { done.add(exact[k]); });

  function tr(s) {
    if (!s) return s;
    var n = norm(s);
    if (!n || done.has(n)) return s;
    var out = exact[n];
    if (out === undefined) {
      for (var i = 0; i < patterns.length; i++) {
        var m = patterns[i].re.exec(n);
        if (m) {
          var vals = m.slice(1), j = 0;
          // {-} takes a value and shows nothing: an English plural ending ("item{n}") Welsh does not use.
          out = patterns[i].to.replace(/\{n\}|\{-\}/g, function (t) { var v = vals[j++] || ''; return t === '{-}' ? '' : v; });
          break;
        }
      }
    }
    if (out === undefined) return s;
    var lead = /^\s*/.exec(s)[0], tail = /\s*$/.exec(s)[0];
    return lead + out + tail;
  }
  api.t = tr;

  var SKIP = { SCRIPT: 1, STYLE: 1, TEXTAREA: 1, CODE: 1, PRE: 1, NOSCRIPT: 1, svg: 1, SVG: 1 };
  var ATTRS = ['placeholder', 'title', 'aria-label', 'alt', 'data-tip'];
  function skipped(el) {
    for (var e = el; e && e.nodeType === 1; e = e.parentNode) {
      if (SKIP[e.nodeName] || e.isContentEditable || (e.hasAttribute && e.hasAttribute('data-no-tr'))) return true;
    }
    return false;
  }
  function doText(node) {
    var v = node.nodeValue;
    if (!v || !/[A-Za-z]/.test(v)) return;
    if (node.parentNode && skipped(node.parentNode)) return;
    var t = tr(v);
    if (t !== v) node.nodeValue = t;
  }
  function doEl(el) {
    if (skipped(el)) return;
    for (var i = 0; i < ATTRS.length; i++) {
      var a = el.getAttribute(ATTRS[i]);
      if (a) { var t = tr(a); if (t !== a) el.setAttribute(ATTRS[i], t); }
    }
    if (el.nodeName === 'INPUT' && /^(button|submit|reset)$/i.test(el.type) && el.value) {
      var tv = tr(el.value); if (tv !== el.value) el.value = tv;
    }
  }
  function walk(root) {
    if (!root) return;
    if (root.nodeType === 3) return doText(root);
    if (root.nodeType !== 1 && root.nodeType !== 9 && root.nodeType !== 11) return;
    if (root.nodeType === 1) { if (skipped(root)) return; doEl(root); }
    var w = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, null);
    var n;
    while ((n = w.nextNode())) {
      if (n.nodeType === 3) doText(n);
      else if (SKIP[n.nodeName] || (n.hasAttribute && n.hasAttribute('data-no-tr'))) { /* children handled by skipped() */ }
      else doEl(n);
    }
  }

  var pending = new Set(), queued = false;
  function flush() {
    queued = false;
    var list = Array.from(pending); pending.clear();
    list.forEach(function (n) { if (n.isConnected !== false) walk(n); });
    if (document.title) { var tt = tr(document.title); if (tt !== document.title) document.title = tt; }
  }
  function queue(n) { pending.add(n); if (!queued) { queued = true; Promise.resolve().then(flush); } }
  var mo = new MutationObserver(function (muts) {
    for (var i = 0; i < muts.length; i++) {
      var m = muts[i];
      if (m.type === 'childList') { for (var j = 0; j < m.addedNodes.length; j++) queue(m.addedNodes[j]); }
      else if (m.type === 'characterData') queue(m.target);
      else if (m.type === 'attributes') queue(m.target);
    }
  });
  function start() {
    walk(document.body);
    mo.observe(document.body, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ATTRS.concat(['value']) });
    if (document.title) document.title = tr(document.title);
  }
  if (document.body) start(); else document.addEventListener('DOMContentLoaded', start);

  // The browser's own dialogs: alert('Saved') says it in Welsh.
  ['alert', 'confirm', 'prompt'].forEach(function (name) {
    var orig = window[name];
    if (typeof orig !== 'function') return;
    window[name] = function (msg) {
      var args = Array.prototype.slice.call(arguments);
      if (typeof msg === 'string') args[0] = tr(msg);
      return orig.apply(window, args);
    };
  });
})();
