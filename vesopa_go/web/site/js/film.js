/* The film (2026-12-20). The YouTube player is only put on the page when the
   visitor taps the still: on some Android phones the player, loaded with the
   page beside the 3D hero, showed Chrome's broken-frame face instead of the
   film. Until the tap there is a plain link to the film on YouTube, so the
   film still opens if this script never runs or the player is blocked. */
(function () {
  'use strict';
  var frames = document.querySelectorAll('.film-frame[data-yt]');
  Array.prototype.forEach.call(frames, function (frame) {
    var link = frame.querySelector('.film-play');
    if (!link) return;
    link.addEventListener('click', function (e) {
      if (e.metaKey || e.ctrlKey || e.shiftKey) return;
      e.preventDefault();
      var id = frame.getAttribute('data-yt');
      var f = document.createElement('iframe');
      f.src = 'https://www.youtube-nocookie.com/embed/' + encodeURIComponent(id) +
        '?rel=0&modestbranding=1&playsinline=1&autoplay=1';
      f.title = 'Vesopa Go, the till in your hand';
      f.setAttribute('allow', 'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share; fullscreen');
      f.setAttribute('allowfullscreen', '');
      f.setAttribute('referrerpolicy', 'strict-origin-when-cross-origin');
      frame.classList.add('playing');
      frame.appendChild(f);
      link.setAttribute('tabindex', '-1');
      link.setAttribute('aria-hidden', 'true');
      // The page's calm music would play over the film: quieten it.
      var snd = document.querySelector('.sound-btn.on');
      if (snd) snd.click();
      try { f.focus(); } catch (err) {}
    });
  });
})();
