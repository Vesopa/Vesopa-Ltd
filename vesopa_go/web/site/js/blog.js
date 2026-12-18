/* go.vesopa.com/blog/vesopa-go (2026-12-18): the moving parts of the launch
   story (css/blog.css). One scroll listener, throttled to a frame; loops run
   only while their section is on screen; reduced motion keeps everything
   still and shown. */
(function () {
  'use strict';
  var root = document.documentElement;
  var reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  requestAnimationFrame(function () { requestAnimationFrame(function () { root.classList.add('ready'); }); });

  function $$(sel, el) { return Array.prototype.slice.call((el || document).querySelectorAll(sel)); }

  // ---- the progress line and the five tiles folding into the phone ----
  var bar = document.querySelector('.progress');
  var hero = document.querySelector('.b-hero');
  var fold = document.querySelector('.fold');
  var ticking = false;
  function paint() {
    ticking = false;
    var max = root.scrollHeight - window.innerHeight;
    if (bar) bar.style.transform = 'scaleX(' + (max > 0 ? Math.min(1, window.scrollY / max) : 0).toFixed(4) + ')';
    if (fold && hero && !reduced) {
      var run = hero.offsetHeight - window.innerHeight;
      var p = run > 0 ? Math.min(1, Math.max(0, (window.scrollY - hero.offsetTop) / (run * .85))) : 1;
      p = p * p * (3 - 2 * p); // ease in and out
      fold.style.setProperty('--p', p.toFixed(4));
    }
  }
  window.addEventListener('scroll', function () { if (!ticking) { ticking = true; requestAnimationFrame(paint); } }, { passive: true });
  window.addEventListener('resize', paint);
  paint();

  // ---- sections rise into view; scenes start when seen ----
  var seen = $$('.reveal, .old-way, .pay-flow, .tv-wall, .mesh, .start-line');
  if (!('IntersectionObserver' in window) || reduced) {
    seen.forEach(function (el) { el.classList.add('in'); });
  } else {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (!e.isIntersecting) return;
        e.target.classList.add('in');
        io.unobserve(e.target);
      });
    }, { rootMargin: '0px 0px -12% 0px', threshold: .12 });
    seen.forEach(function (el) { io.observe(el); });
  }

  // A loop that ticks only while its element is on screen.
  function whileVisible(el, every, fn) {
    if (!el || reduced) return;
    var timer = null;
    function start() { if (!timer) timer = setInterval(fn, every); }
    function stop() { clearInterval(timer); timer = null; }
    if (!('IntersectionObserver' in window)) { start(); return; }
    new IntersectionObserver(function (es) { es[0].isIntersecting && !document.hidden ? start() : stop(); }, { threshold: .2 }).observe(el);
    document.addEventListener('visibilitychange', function () { if (document.hidden) stop(); });
    return { stop: stop, start: start };
  }

  // ---- one app, five jobs: tabs that move on by themselves until touched ----
  var stage = document.querySelector('.jobs-stage');
  if (stage) {
    var tabs = $$('[role="tab"]', stage);
    var views = $$('.jv-device', stage);
    var cur = 0;
    function show(i) {
      cur = i;
      tabs.forEach(function (t, k) { t.setAttribute('aria-selected', String(k === i)); });
      views.forEach(function (v, k) { v.classList.toggle('on', k === i); });
      // restart the lime bar under the chosen tab
      var b = tabs[i].querySelector('.tab-bar');
      if (b) { b.style.display = 'none'; void b.offsetWidth; b.style.display = ''; }
    }
    if (!reduced) stage.classList.add('auto');
    var loop = whileVisible(stage, 5000, function () { show((cur + 1) % tabs.length); });
    tabs.forEach(function (t, i) {
      t.addEventListener('click', function () {
        stage.classList.remove('auto');
        if (loop) loop.stop(), loop = null;
        show(i);
      });
    });
    stage.querySelector('.jobs-tabs').addEventListener('keydown', function (e) {
      var d = e.key === 'ArrowDown' || e.key === 'ArrowRight' ? 1 : e.key === 'ArrowUp' || e.key === 'ArrowLeft' ? -1 : 0;
      if (!d) return;
      e.preventDefault();
      var n = (cur + d + tabs.length) % tabs.length;
      tabs[n].click(); tabs[n].focus();
    });
  }

  // ---- the back office: a job chosen there lands on the device ----
  var sels = $$('.bo-sel[data-cycle]');
  var lbls = $$('.bo-lbl');
  var step = 0;
  whileVisible(document.querySelector('.bo'), 2600, function () {
    step++;
    sels.forEach(function (s, i) {
      var opts = s.getAttribute('data-cycle').split('|');
      var next = opts[step % opts.length];
      if (s.textContent === next) return;
      s.textContent = next;
      s.classList.add('flash');
      setTimeout(function () { s.classList.remove('flash'); }, 700);
      var l = lbls[i];
      if (!l) return;
      setTimeout(function () { l.classList.add('swap'); }, 500);
      setTimeout(function () { l.textContent = next; l.classList.remove('swap'); }, 820);
    });
  });

  // ---- the reader: each card taps the phone in turn ----
  var cards = $$('.rs-card');
  var c = -1;
  whileVisible(document.querySelector('.reader-scene'), 1500, function () {
    if (c >= 0) cards[c].classList.remove('tap');
    c = (c + 1) % cards.length;
    cards[c].classList.add('tap');
  });

  // ---- the TV changes screens ----
  var tvs = $$('.tvw-scr img');
  var t = 0;
  whileVisible(document.querySelector('.tv-wall'), 3600, function () {
    tvs[t].classList.remove('on');
    t = (t + 1) % tvs.length;
    tvs[t].classList.add('on');
  });
})();
