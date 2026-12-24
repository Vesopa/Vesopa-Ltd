/* "Turn it in 3D" on play.vesopa.com's home page. The 3D itself (home/reader-3d.js,
   made by tools/play_films/reader) is fetched only when the button is pressed. */
(function () {
  'use strict';
  var button = document.getElementById('turn'), box = button && document.querySelector('#reader .film'), view = null, busy = false;
  if (!button || !window.WebGLRenderingContext) return;
  button.hidden = false;

  function label() { var was = button.textContent; button.textContent = button.dataset.label; button.dataset.label = was; }
  function code() {
    if (window.vesopaReader3d) return Promise.resolve();
    return new Promise(function (yes, no) {
      var s = document.createElement('script'); s.src = button.dataset.src; s.onload = yes;
      s.onerror = function () { s.remove(); no(new Error('not fetched')); }; document.head.appendChild(s);
    });
  }
  function back() {
    if (view) view.stop();
    view = null; box.classList.remove('in3d', 'turned'); var c = box.querySelector('canvas'); if (c) c.remove();
  }
  button.addEventListener('click', function () {
    if (busy) return;
    if (view) { back(); label(); return; }
    busy = true; button.setAttribute('aria-busy', 'true');
    code().then(function () {
      var c = document.createElement('canvas'); c.tabIndex = 0; c.setAttribute('role', 'img'); c.setAttribute('aria-label', box.dataset.label);
      c.addEventListener('turned', function () { box.classList.add('turned'); });
      box.appendChild(c); box.classList.add('in3d'); view = window.vesopaReader3d(c); label();
      if (box.getBoundingClientRect().top < 0) box.scrollIntoView({ block: 'nearest' });
    }).catch(function () { back(); button.hidden = true; }) // no 3D on this device: the picture stays
      .then(function () { busy = false; button.removeAttribute('aria-busy'); });
  });
})();
