/* go.vesopa.com's switches (owner, 2026-12-18), set on admin.vesopa.com >
   Websites (vesopa_admin/src/go_site.js):
     intro     the Vesopa V intro, with the choice of sound (js/sound.js)
     announce  the "Now on Google Play" strip at the top
   Loaded in <head>, before the page draws: the last answer this browser had
   is applied at once, so nothing flashes, and a fresh one is asked for.
   window.goSwitches is a promise of { intro, announce }; if admin cannot be
   reached, both stay on, as the site was before the switches. */
(function () {
  'use strict';
  var KEY = 'go-switches';
  var URL = 'https://admin.vesopa.com/public/go-site.json';
  var ON = { intro: true, announce: true };
  var root = document.documentElement;
  var cached = null;
  try { cached = JSON.parse(localStorage.getItem(KEY) || 'null'); } catch (e) {}

  function apply(s) {
    root.classList.toggle('no-announce', s.announce === false);
    root.classList.toggle('no-intro', s.intro === false);
  }
  if (cached) apply(cached);

  var fresh = (window.fetch ? fetch(URL, { mode: 'cors', credentials: 'omit' }) : Promise.reject())
    .then(function (r) { return r.ok ? r.json() : null; })
    .catch(function () { return null; })
    .then(function (s) {
      if (!s || typeof s !== 'object') return cached || ON;
      try { localStorage.setItem(KEY, JSON.stringify(s)); } catch (e) {}
      apply(s);
      return s;
    });

  // Never keep a visitor waiting: a returning one waits a moment for the
  // newest answer, a first one a little longer, then the page goes on.
  window.goSwitches = Promise.race([fresh, new Promise(function (done) {
    setTimeout(function () { done(cached || ON); }, cached ? 450 : 1500);
  })]);
})();
