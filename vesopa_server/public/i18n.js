/*
 * Welsh (Cymraeg) for the back office.
 *
 * The back office draws its pages from app.js, v2.js and the rest with
 * English typed straight into them, so rather than wrap thousands of strings
 * this translates what is on the page: every text node, and the placeholder,
 * title, aria-label and button value attributes, as they appear (a
 * MutationObserver), plus alert(), confirm() and prompt().
 *
 * The catalogue is i18n/cy.js (window.VESOPA_CY), written by
 * tool/welsh_strings.py --build from shared/welsh/cy.json. A string built
 * with values ('Paid £4.50 by card') is matched against templates
 * ('Paid {0} by card'). Anything not in the catalogue stays in English.
 *
 * Nothing changes in English: with English chosen this file only defines
 * VesopaLang and returns. The choice is kept on this device
 * (localStorage 'vesopa.lang'), like Appearance. Changing it reloads the page.
 */
(function () {
  'use strict';

  var KEY = 'vesopa.lang';
  var lang = 'en';
  try { lang = localStorage.getItem(KEY) === 'cy' ? 'cy' : 'en'; } catch (e) { /* private mode */ }

  var VesopaLang = {
    code: lang,
    languages: [['en', 'English (UK)'], ['cy', 'Cymraeg']],
    set: function (next) {
      if (next !== 'cy' && next !== 'en') return;
      try { localStorage.setItem(KEY, next); } catch (e) { /* private mode */ }
      if (next !== lang) location.reload();
    },
    t: function (s) { return s; },
  };
  if (lang !== 'cy') { window.VesopaLang = VesopaLang; return; }
  // The catalogue is only fetched for Welsh. Written into the page while it
  // is still being read, so it arrives before anything is drawn; this file
  // then runs once more with it in place.
  if (!window.VESOPA_CY) {
    window.VesopaLang = VesopaLang;
    if (document.readyState === 'loading') {
      document.write('<script src="/i18n/cy.js"><\/script><script src="/i18n.js"><\/script>');
    }
    return;
  }
  if (window.VesopaLang && window.VesopaLang.started) return;
  VesopaLang.started = true;
  window.VesopaLang = VesopaLang;

  document.documentElement.setAttribute('lang', 'cy');
  var cat = window.VESOPA_CY || { exact: {}, templates: {} };
  var exact = cat.exact || {};
  var templates = null;
  var cache = new Map();

  function escapeRe(s) { return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }

  function buildTemplates() {
    var list = [];
    Object.keys(cat.templates || {}).forEach(function (en) {
      var order = [];
      var parts = [];
      var re = '^';
      var last = 0;
      en.replace(/\{(\d+)\}/g, function (m, n, at) {
        var lit = en.slice(last, at);
        parts.push(lit);
        re += escapeRe(lit) + '([\\s\\S]*?)';
        order.push(+n);
        last = at + m.length;
        return m;
      });
      var tail = en.slice(last);
      parts.push(tail);
      re += escapeRe(tail) + '$';
      var longest = '';
      parts.forEach(function (p) { if (p.trim().length > longest.length) longest = p.trim(); });
      list.push({ re: new RegExp(re), order: order, cy: cat.templates[en], longest: longest });
    });
    list.sort(function (a, b) { return b.longest.length - a.longest.length; });
    return list;
  }

  var ENGLISH_WORD = /^\s*(this|that|these|those|it|them|the|a|an|all|one|each|every|your|my|our|their|his|her|its|here|there)\s*$/i;

  function fromTemplate(s) {
    templates = templates || buildTemplates();
    for (var i = 0; i < templates.length; i++) {
      var t = templates[i];
      if (t.longest && s.indexOf(t.longest) < 0) continue;
      var m = t.re.exec(s);
      if (!m) continue;
      var values = {};
      var english = false;
      for (var k = 0; k < t.order.length; k++) {
        values[t.order[k]] = m[k + 1] || '';
        if (ENGLISH_WORD.test(values[t.order[k]])) english = true;
      }
      // "Make this the main till?" is not "Make {0} the main till?" with a
      // value of "this": better left in English than half translated.
      if (english) continue;
      return t.cy.replace(/\{(\d+)\}/g, function (p, n, at) {
        var v = values[+n] || '';
        // An English plural ending glued to a noun ("item{1}"): Welsh keeps
        // the noun singular after a number.
        if (/^(s|es)$/.test(v) && /[A-Za-zÀ-ÿŵŷ]$/.test(t.cy.slice(0, at))) return '';
        var tv = exact[v.trim()];
        return tv || v;
      });
    }
    return null;
  }

  /** s in Welsh, keeping its outer spaces. Unchanged if not known. */
  function t(s) {
    if (!s) return s;
    var hit = cache.get(s);
    if (hit !== undefined) return hit;
    var out = s;
    var core = s.replace(/\s+/g, ' ').trim();
    if (core && /[A-Za-z]{2}/.test(core)) {
      var cy = Object.prototype.hasOwnProperty.call(exact, core) ? exact[core] : fromTemplate(core);
      if (cy != null && cy !== core) {
        var lead = /^\s*/.exec(s)[0];
        var trail = /\s*$/.exec(s)[0];
        out = lead + cy + trail;
      }
    }
    if (cache.size > 8000) cache.clear();
    cache.set(s, out);
    return out;
  }
  VesopaLang.t = t;

  var SKIP = { SCRIPT: 1, STYLE: 1, TEXTAREA: 1, CODE: 1, PRE: 1, NOSCRIPT: 1, svg: 1, SVG: 1 };
  var ATTRS = ['placeholder', 'title', 'aria-label', 'alt'];
  // What we wrote, per node, so an app change is told from our own.
  var mine = new WeakMap();

  function skipped(el) {
    for (var e = el; e && e.nodeType === 1; e = e.parentNode) {
      if (SKIP[e.nodeName] || e.isContentEditable || e.getAttribute('translate') === 'no' || e.hasAttribute('data-no-cy')) return true;
    }
    return false;
  }

  function doText(node) {
    var v = node.nodeValue;
    if (!v || !/[A-Za-z]/.test(v)) return;
    if (mine.get(node) === v) return;
    if (skipped(node.parentNode)) return;
    var cy = t(v);
    if (cy !== v) {
      mine.set(node, cy);
      node.nodeValue = cy;
    }
  }

  function doAttrs(el) {
    if (el.nodeType !== 1 || SKIP[el.nodeName]) return;
    for (var i = 0; i < ATTRS.length; i++) {
      var a = ATTRS[i];
      var v = el.getAttribute(a);
      if (!v || !/[A-Za-z]/.test(v)) continue;
      var cy = t(v);
      if (cy !== v) el.setAttribute(a, cy);
    }
    if (el.nodeName === 'INPUT' && (el.type === 'button' || el.type === 'submit') && el.value) {
      var bv = t(el.value);
      if (bv !== el.value) el.value = bv;
    }
  }

  function walk(root) {
    if (!root) return;
    if (root.nodeType === 3) { doText(root); return; }
    if (root.nodeType !== 1 && root.nodeType !== 11) return;
    if (root.nodeType === 1) {
      if (SKIP[root.nodeName] || skipped(root)) return;
      doAttrs(root);
    }
    var tw = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, {
      acceptNode: function (n) {
        if (n.nodeType === 1 && (SKIP[n.nodeName] || n.isContentEditable || n.getAttribute('translate') === 'no' || n.hasAttribute('data-no-cy'))) return NodeFilter.FILTER_REJECT;
        return NodeFilter.FILTER_ACCEPT;
      },
    });
    var n;
    while ((n = tw.nextNode())) {
      if (n.nodeType === 3) {
        var v = n.nodeValue;
        if (v && /[A-Za-z]/.test(v) && mine.get(n) !== v) {
          var cy = t(v);
          if (cy !== v) { mine.set(n, cy); n.nodeValue = cy; }
        }
      } else {
        doAttrs(n);
      }
    }
  }

  var obs = new MutationObserver(function (list) {
    for (var i = 0; i < list.length; i++) {
      var m = list[i];
      if (m.type === 'childList') {
        for (var j = 0; j < m.addedNodes.length; j++) walk(m.addedNodes[j]);
      } else if (m.type === 'characterData') {
        doText(m.target);
      } else if (m.type === 'attributes') {
        var v = m.target.getAttribute(m.attributeName);
        if (v && /[A-Za-z]/.test(v)) {
          var cy = t(v);
          if (cy !== v) m.target.setAttribute(m.attributeName, cy);
        }
      }
    }
  });
  obs.observe(document.documentElement, {
    childList: true, subtree: true, characterData: true,
    attributes: true, attributeFilter: ATTRS,
  });
  walk(document.documentElement);
  document.addEventListener('DOMContentLoaded', function () { walk(document.body); });

  var _alert = window.alert, _confirm = window.confirm, _prompt = window.prompt;
  window.alert = function (msg) { return _alert.call(window, typeof msg === 'string' ? t(msg) : msg); };
  window.confirm = function (msg) { return _confirm.call(window, typeof msg === 'string' ? t(msg) : msg); };
  window.prompt = function (msg, def) { return _prompt.call(window, typeof msg === 'string' ? t(msg) : msg, def); };
  var title = document.title;
  if (title) document.title = t(title);
})();
