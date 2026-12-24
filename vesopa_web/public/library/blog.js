/*
 * Blog pictures: a sheen over the blur while a picture is on its way, then a
 * fade to the real one (src/blog-images.js, .bl-pic in brand.css).
 *
 * The browser decides when to fetch each picture (loading="lazy": as it nears
 * the screen). This only watches, so with no script the pictures still load.
 */
(function () {
  'use strict';

  function done(box) {
    box.classList.remove('is-waiting');
    box.classList.add('is-in');
  }

  function failed(box, img) {
    // The resized copy did not come: the picture as it was uploaded, once.
    if (img.srcset) {
      img.removeAttribute('sizes');
      img.removeAttribute('srcset');
      return;
    }
    box.classList.remove('is-waiting');
  }

  document.querySelectorAll('.bl-pic').forEach(function (box) {
    var img = box.querySelector('img');
    if (!img) return;
    if (img.complete && img.naturalWidth) { done(box); return; }
    box.classList.add('is-waiting');
    img.addEventListener('load', function () { done(box); });
    img.addEventListener('error', function () { failed(box, img); });
    // It failed before this script ran.
    if (img.complete && img.currentSrc) failed(box, img);
  });
}());
