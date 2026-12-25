/* The film (2026-12-25): our own file in an ordinary player, put on the page when
   the visitor taps the still, so nothing is fetched before that. The tap also
   lets it play with sound. Without this script the still is a link to the file. */
(function () {
  'use strict';
  Array.prototype.forEach.call(document.querySelectorAll('.film-frame[data-film]'), function (frame) {
    var link = frame.querySelector('.film-play');
    if (!link) return;
    link.addEventListener('click', function (e) {
      if (e.metaKey || e.ctrlKey || e.shiftKey) return;
      e.preventDefault();
      if (frame.classList.contains('playing')) return;
      var v = document.createElement('video'), still = link.querySelector('img');
      v.controls = true; v.playsInline = true; v.setAttribute('playsinline', ''); v.preload = 'auto';
      if (still) v.poster = still.src;
      v.setAttribute('aria-label', 'Vesopa Go, the till in your hand');
      var words = frame.getAttribute('data-captions');
      if (words) {
        var t = document.createElement('track');
        t.kind = 'captions'; t.srclang = 'en'; t.label = 'English'; t.src = words; v.appendChild(t);
      }
      v.src = frame.getAttribute('data-film');
      frame.classList.add('playing');
      frame.appendChild(v);
      link.setAttribute('tabindex', '-1');
      link.setAttribute('aria-hidden', 'true');
      // The page's calm music would play over the film: quieten it.
      var snd = document.querySelector('.sound-btn.on');
      if (snd) snd.click();
      var p = v.play(); if (p && p.catch) p.catch(function () { /* its own play button is there */ });
      try { v.focus({ preventScroll: true }); } catch (err) {}
    });
  });
})();
