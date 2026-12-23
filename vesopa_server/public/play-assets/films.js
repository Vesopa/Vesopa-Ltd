/* The short films on play.vesopa.com (owner, 2026-12-23: "only play the visible
   area to the user and rest pause").

   A film is <span class="film"><img><video data-src></span>: the still is the
   page's own picture and stays if anything here does not run. A film
   - is fetched only as it comes near the screen,
   - plays only while it is on screen, in a tab that is showing, and (in the
     first picture) while its button is the one chosen,
   - has no sound track, no controls and no autoplay attribute, so a phone never
     takes it for something playing.
   With less motion or Save-Data asked for there are only the stills. */
(function () {
  'use strict';
  var films = [].slice.call(document.querySelectorAll('video[data-src]'));
  var saving = navigator.connection && navigator.connection.saveData;
  if (!films.length || saving || !('IntersectionObserver' in window) || matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  var buttons = [].slice.call(document.querySelectorAll('.hold'));
  var held = false;

  function chosen(v) { var b = v.dataset.when && document.getElementById(v.dataset.when); return !b || b.checked; }
  function fetchFilm(v) { if (!v.getAttribute('src')) { v.preload = 'auto'; v.src = v.dataset.src; } }
  function turn(v) {
    if (v.near && chosen(v) && !held) fetchFilm(v);
    if (v.seen && chosen(v) && !held && !document.hidden) {
      fetchFilm(v);
      if (v.paused) { var p = v.play(); if (p && p.catch) p.catch(function () {}); }
    } else if (!v.paused) v.pause();
  }
  function all() { films.forEach(turn); }
  function watch(what, options) {
    var io = new IntersectionObserver(function (es) { es.forEach(function (e) { e.target[what] = e.isIntersecting; turn(e.target); }); }, options);
    films.forEach(function (v) { io.observe(v); });
  }

  films.forEach(function (v) {
    v.muted = true;
    // Only a film that is really running covers its still.
    v.addEventListener('playing', function () { v.classList.add('on-air'); });
  });
  watch('near', { rootMargin: '300px 0px' });
  watch('seen', { threshold: 0.3 });
  document.addEventListener('visibilitychange', all);
  document.addEventListener('change', all);

  // One press holds every film on the page, wherever it is pressed.
  buttons.forEach(function (b) {
    b.hidden = false;
    b.addEventListener('click', function () {
      held = !held;
      buttons.forEach(function (x) { // its two names change places: Pause the films, Play the films
        var name = x.getAttribute('aria-label'); x.setAttribute('aria-label', x.dataset.label); x.dataset.label = name;
        x.classList.toggle('held', held);
      });
      all();
    });
  });
})();
