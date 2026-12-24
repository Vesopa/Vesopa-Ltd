/*
 * The seasonal look of vesopaepos.com and vesopasoftware.com: "Baubles"
 * (owner, 2026-12-24). CANONICAL COPY: shared/season (see its README);
 * tool/sync_season.py puts it in both sites.
 *
 *   christmas  glossy baubles and a little snow
 *   eve        a mirror ball, spots of light, a countdown to midnight
 *   newyear    foil 2027 balloons and confetti
 *   off        the site as it always is
 *
 * What shows is set on admin.vesopa.com > Websites > Seasonal look. By itself
 * it follows the dates there, in UK time, and goes back to the regular look on
 * the last one. If admin cannot be reached the dates below are used, so the
 * look still leaves by itself.
 *
 * Loaded in <head>: <script src=".../season.js" data-site="epos|software">.
 * The styles and pictures are fetched only when there is something to show.
 * At Christmas each visitor first sees ten seconds of "Merry Christmas", once
 * (opening.js; owner, 2026-12-24): that it was seen is the one thing kept in the
 * browser. It changes no link, form or address, and puts back every word it hides. ?season=christmas|eve|newyear|off shows one look
 * to whoever opens that address, for a check before it is live.
 */
(function () {
  'use strict';
  var me = document.currentScript;
  if (!me || !document.documentElement.classList || !window.Promise) return;
  var ADMIN = 'https://admin.vesopa.com/public/season.json';
  var BASE = me.src.replace(/[^/]*$/, '');
  var SITE = me.getAttribute('data-site') === 'software' ? 'software' : 'epos';
  var FILM = 'https://vesopa.com/?2026'; // the year in ten short scenes
  var LOOKS = ['christmas', 'eve', 'newyear', 'off'];
  var root = document.documentElement;

  var settings = {
    show: 'auto', epos: true, software: true, motion: true, countdown: true,
    dates: { christmas: '2026-12-24', eve: '2026-12-31', newyear: '2027-01-01', end: '2027-01-07' }
  };

  // ---- Time, in the UK whatever the visitor's own time zone ------------------

  var skew = 0; // how far the visitor's clock is out, when it is badly out
  var now = function () { return Date.now() + skew; };

  /** What a clock on a wall in the UK reads at t, written as if it were UTC. */
  function ukWall(t) {
    try {
      var p = {};
      new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric' })
        .formatToParts(new Date(t)).forEach(function (x) { p[x.type] = Number(x.value); });
      var w = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute, p.second);
      return isNaN(w) ? t : w;
    } catch (e) { return t; } // winter time in the UK is UTC
  }

  /** The moment a date ("2027-01-01") begins in the UK. */
  function startOf(date) {
    var d = date.split('-');
    var t = Date.UTC(Number(d[0]), Number(d[1]) - 1, Number(d[2]));
    return t - (ukWall(t) - t);
  }

  function lookNow() {
    if (asked) return asked;
    if (!settings[SITE]) return 'off';
    if (settings.show !== 'auto') return settings.show;
    var t = now(), d = settings.dates;
    if (t >= startOf(d.end) || t < startOf(d.christmas)) return 'off';
    return t >= startOf(d.newyear) ? 'newyear' : t >= startOf(d.eve) ? 'eve' : 'christmas';
  }

  /** The admin's answer, taking only what is as it should be. */
  function take(s) {
    if (!s || typeof s !== 'object') return;
    if (s.show === 'auto' || LOOKS.indexOf(s.show) >= 0) settings.show = s.show;
    ['epos', 'software', 'motion', 'countdown'].forEach(function (k) { if (typeof s[k] === 'boolean') settings[k] = s[k]; });
    var d = s.dates || {}, keys = ['christmas', 'eve', 'newyear', 'end'];
    var good = keys.every(function (k, i) { return /^\d{4}-\d{2}-\d{2}$/.test(d[k]) && (!i || d[k] > d[keys[i - 1]]); });
    if (good) keys.forEach(function (k) { settings.dates[k] = d[k]; });
    if (typeof s.now === 'number') { var off = s.now - Date.now(); skew = Math.abs(off) > 10 * 60000 ? off : 0; }
  }

  var asked = (/[?&]season=([a-z]+)/.exec(location.search) || [])[1];
  if (LOOKS.indexOf(asked) < 0) asked = '';

  // ---- Words -------------------------------------------------------------------

  var cy = /^cy/i.test(root.lang || '');
  var WORDS = {
    christmas: ['Merry Christmas', 'Nadolig Llawen'],
    eve: ['New Year’s Eve', 'Nos Galan'],
    newyear: ['Happy New Year', 'Blwyddyn Newydd Dda']
  };
  var UNITS = cy ? ['Diwrnod', 'Awr', 'Munud', 'Eiliad', 'tan'] : ['Days', 'Hours', 'Minutes', 'Seconds', 'to'];

  // ---- Drawing -----------------------------------------------------------------

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text !== undefined) e.textContent = text;
    return e;
  }

  function picture(name, w, h, alt) {
    var i = new Image(w, h);
    // A picture that does not arrive takes its thread with it: no broken-image box.
    i.onerror = function () { var b = i.parentNode; (b && /^sn-b /.test(b.className) ? b : i).style.display = 'none'; };
    i.src = BASE + 'img/' + name + '.webp';
    i.alt = alt || '';
    i.decoding = 'async';
    return i;
  }

  /** One bauble on its thread; where it hangs and how big is in season.css. */
  function bauble(name, place) {
    var b = el('div', 'sn-b sn-' + place);
    b.appendChild(el('i'));
    b.appendChild(picture(name, 604, 700));
    return b;
  }

  var HANG = {
    christmas: [['black', 'l2'], ['gold', 'l3'], ['lime', 'l1'], ['lime', 'r3'], ['black', 'r2'], ['gold', 'r1']],
    eve: [['black', 'l3'], ['gold', 'l1'], ['mirror', 'r1']],
    newyear: []
  };
  var CORNER = {
    christmas: [['lime', 'c1'], ['gold', 'c2'], ['black', 'c3'], ['lime', 'c4']],
    eve: [['gold', 'c1'], ['black', 'c2'], ['mirror', 'c3']],
    newyear: [['lime', 'c1'], ['gold', 'c2'], ['gold', 'c3'], ['lime', 'c4']]
  };

  function layer(look) {
    var box = el('div', 'sn sn-is-' + look);
    box.setAttribute('aria-hidden', 'true');
    var air = look === 'eve' ? ['sn-spots', 'sn-spots two'] : [look === 'newyear' ? 'sn-confetti' : 'sn-snow'];
    air.forEach(function (c) { box.appendChild(el('div', c)); });
    HANG[look].forEach(function (b) { box.appendChild(bauble(b[0], b[1])); });
    return box;
  }

  function greeting(look) {
    var p = el('p', 'sn-greet'), w = WORDS[look], first = el('span', '', w[cy ? 1 : 0]), second = el('span', 'sn-two', w[cy ? 0 : 1]);
    first.lang = cy ? 'cy' : 'en'; second.lang = cy ? 'en' : 'cy';
    p.appendChild(first); p.appendChild(document.createTextNode(' · ')); p.appendChild(second);
    if (look === 'christmas') {
      var a = el('a', 'sn-film', cy ? 'Gweld ein 2026' : 'See our 2026'); a.href = FILM;
      p.appendChild(document.createTextNode(' · ')); p.appendChild(a);
    }
    return p;
  }

  var ticking = null;

  /** Days (when there are any), hours, minutes and seconds to the first of January. */
  function clock() {
    var end = startOf(settings.dates.newyear), box = el('div', 'sn-clock'), n = [];
    box.setAttribute('role', 'timer');
    for (var i = 0; i < 4; i++) {
      var c = el('div'), b = el('b', '', '00');
      c.appendChild(b); c.appendChild(el('span', '', UNITS[i])); box.appendChild(c); n.push(b);
    }
    box.appendChild(el('em', '', UNITS[4] + ' ' + settings.dates.newyear.slice(0, 4)));
    function tick() {
      var left = Math.max(0, Math.ceil((end - now()) / 1000));
      var v = [Math.floor(left / 86400), Math.floor(left / 3600) % 24, Math.floor(left / 60) % 60, left % 60];
      n[0].parentNode.hidden = !v[0];
      v.forEach(function (x, k) { var t = (x < 10 && k ? '0' : '') + x; if (n[k].textContent !== t) n[k].textContent = t; });
      ticking = setTimeout(tick, 1005 - now() % 1000); // as each second begins
      if (!left) refresh();
    }
    tick();
    return box;
  }

  /** Where things go on each site's home page. */
  function hero() {
    if (SITE === 'software') {
      var s = document.getElementById('s0'), col = s && s.querySelector('.col');
      return col && { box: s, first: s.firstChild, words: col, label: col.querySelector('.num'), foot: col.querySelector('.hero-meta') };
    }
    var c = document.querySelector('.container_1'), stage = c && c.querySelector('.vh-stage'), inner = c && c.querySelector('.vh-inner');
    return stage && inner && { box: c, first: stage.nextSibling, words: inner, label: inner.querySelector('.vh-eyebrow'), foot: c.querySelector('.vh-proof') };
  }

  // Paying, ordering and accounts stay plain; so do pages whose words run wider
  // than the space the small baubles hang in.
  var PLAIN = /^(\/cy)?\/(admin|account|trial|subscribe|checkout|pay|payment|hardware\/(checkout|order|invoice)|received|download|help|training|career)/;

  var made = [], hidden = [], shown = 'off', watcher = null;

  function put(node, parent, before) { parent.insertBefore(node, before || null); made.push(node); return node; }
  function hide(node) { if (node) { node.classList.add('sn-hidden'); hidden.push(node); } }

  function clear() {
    clearTimeout(ticking);
    if (watcher) { watcher.disconnect(); watcher = null; }
    made.forEach(function (n) { if (n.parentNode) n.parentNode.removeChild(n); });
    hidden.forEach(function (n) { n.classList.remove('sn-hidden'); });
    made = []; hidden = [];
    root.classList.remove('season', 'season-christmas', 'season-eve', 'season-newyear', 'season-still', 'season-here');
  }

  function draw(look) {
    clear();
    shown = look;
    if (look === 'off') return;
    root.classList.add('season', 'season-' + look);
    if (!settings.motion) root.classList.add('season-still');
    // vesopasoftware.com opens on a dark page that asks about sound: Christmas hangs there too.
    var gate = SITE === 'software' && document.getElementById('loader'), inner = gate && gate.querySelector('.ld-inner');
    if (inner) { put(layer(look), gate, gate.firstChild); put(greeting(look), inner, inner.firstChild).classList.add('sn-gate'); }
    var h = hero();
    if (h) {
      var box = put(layer(look), h.box, h.first);
      if (look === 'newyear' && settings.dates.newyear.slice(0, 4) === '2027') {
        var foil = picture('2027', 1100, 293, '2027');
        foil.className = 'sn-foil';
        put(foil, h.words, h.words.firstChild);
      }
      if (h.label) { put(greeting(look), h.label.parentNode, h.label); hide(h.label); }
      if (look === 'eve' && settings.countdown && h.foot && startOf(settings.dates.newyear) > now()) { put(clock(), h.foot.parentNode, h.foot); hide(h.foot); }
      // Nothing moves while it is out of sight, and the software site's own
      // points of light step back while the baubles are on the screen.
      if (window.IntersectionObserver) {
        watcher = new IntersectionObserver(function (e) {
          var here = e[e.length - 1].isIntersecting;
          box.classList.toggle('sn-rest', !here);
          root.classList.toggle('season-here', here);
        });
        watcher.observe(h.box);
      }
      return;
    }
    var bar = SITE === 'epos' && !PLAIN.test(location.pathname) && document.querySelector('body > .header');
    if (!bar) return;
    var corner = el('div', 'sn-corner');
    corner.setAttribute('aria-hidden', 'true');
    CORNER[look].forEach(function (b) { corner.appendChild(bauble(b[0], b[1])); });
    put(corner, bar.parentNode, bar.nextSibling);
  }

  // ---- Showing it ----------------------------------------------------------------

  var styles = null;
  function withStyles() {
    if (!styles) {
      styles = new Promise(function (ok, no) {
        var l = document.createElement('link');
        // data-href: the site's own address for the styles, with its version on it.
        l.rel = 'stylesheet'; l.href = me.getAttribute('data-href') || BASE + 'season.css' + (/\?.*/.exec(me.src) || [''])[0];
        l.setAttribute('blocking', 'render');
        l.onload = ok; l.onerror = no;
        document.head.appendChild(l);
      });
    }
    return styles;
  }

  // ---- The opening ---------------------------------------------------------------

  var SEEN = 'vesopa-christmas-2026', opened = null, cover = null;

  function uncover() { if (cover) { cover.remove(); cover = null; } }

  /** Ten seconds of Merry Christmas before the first page a visitor opens, once. */
  function opening() {
    var forced = /[?&]opening=1(&|$)/.test(location.search), seen = false;
    try { seen = localStorage.getItem(SEEN) === '1'; } catch (e) { seen = true; } // cannot remember it: better never than on every page
    if (!forced && (seen || lookNow() !== 'christmas' || PLAIN.test(location.pathname) || /bot|crawl|spider|lighthouse|headless/i.test(navigator.userAgent))) return;
    if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    try { localStorage.setItem(SEEN, '1'); } catch (e) { return; }
    // Somebody who comes from the film, or from the other website, has just seen it.
    if (!forced && /^https:\/\/(www\.)?(vesopa\.com|vesopaepos\.com|vesopasoftware\.com)\//.test(document.referrer)) return;
    cover = document.createElement('div'); cover.style.cssText = 'position:fixed;inset:0;z-index:2147483500;background:#0B0E0A'; root.appendChild(cover);
    var s = document.createElement('script'); s.src = BASE + 'opening.js' + (/\?.*/.exec(me.src) || [''])[0];
    s.onload = function () { if (cover && window.VesopaOpening) opened = window.VesopaOpening.play({ go: cy ? 'Gweld ein 2026' : 'See our 2026', href: FILM }); setTimeout(uncover, 600); };
    s.onerror = uncover; setTimeout(uncover, 3000);
    document.head.appendChild(s);
  }

  var ready = new Promise(function (ok) {
    if (document.readyState !== 'loading') ok(); else document.addEventListener('DOMContentLoaded', ok);
  });
  var started = false, drawnWith = '';

  // The room above the words is made before the page is first painted, so the
  // headline does not jump when the baubles arrive.
  var first = lookNow();
  if (first !== 'off') { root.classList.add('season', 'season-' + first); withStyles().then(null, function () {}); }
  opening();

  function refresh() {
    if (!started) return;
    var look = lookNow(), key = look + JSON.stringify(settings);
    if (key === drawnWith) return;
    if (look === 'off') { drawnWith = key; draw('off'); return; }
    // Without its styles the look would be loose pictures on the page: not drawn at all.
    withStyles().then(function () {
      if (lookNow() !== look) { refresh(); return; }
      drawnWith = key;
      draw(look);
    }, function () {});
  }

  function ask() {
    if (!window.fetch) return Promise.resolve();
    return fetch(ADMIN, { mode: 'cors', credentials: 'omit' })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (s) {
        take(s);
        // Switched off in admin, or asked to stand still: the opening goes at once.
        if (!/[?&]opening=1(&|$)/.test(location.search) && (lookNow() !== 'christmas' || !settings.motion)) { uncover(); if (opened) opened.stop(true); }
        refresh();
      })
      .catch(function () {});
  }

  // A moment for the admin's answer, so a look that is switched off never flashes up.
  Promise.all([ready, Promise.race([ask(), new Promise(function (ok) { setTimeout(ok, 4000); })])])
    .then(function () { started = true; refresh(); });

  // A page left open changes with the date, and with the admin's switch.
  setInterval(refresh, 30000);
  setInterval(function () { if (!document.hidden) ask(); }, 3 * 60000);
  document.addEventListener('visibilitychange', function () { if (!document.hidden) { refresh(); ask(); } });
}());
