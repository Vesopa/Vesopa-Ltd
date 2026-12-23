/* go.vesopa.com sound (2026-11-06), like vesopasoftware.com's: nothing plays
   until asked for (browsers would block it anyway). The music is media/calm-piano.mp3,
   the one the owner chose by ear (tool/make_site_sounds.py), looping quietly;
   the app's own sounds are a soft wooden tap on each step of the sale and a
   gentle chime on the last, made here with Web Audio. */
(function () {
  'use strict';
  var btn = document.querySelector('.sound-btn');
  var AC = window.AudioContext || window.webkitAudioContext;
  if (!btn) return;
  if (!AC) { btn.hidden = true; return; }

  var ctx = null, master = null, fx = null, on = false, stopping = null;
  var LEVEL = 1;        // the file is already mixed quiet
  // Played with Web Audio, not an <audio> element: for an <audio> of any length
  // Chrome on Android puts a player in the phone's notifications (the owner,
  // 2026-12-23, on Android: "the player running inside the chrome").
  var tune = null, music = null;
  function play() {
    if (tune) return start();
    fetch('/media/calm-piano.mp3').then(function (r) { return r.arrayBuffer(); })
      .then(function (b) { return new Promise(function (yes, no) { ctx.decodeAudioData(b, yes, no); }); })
      .then(function (t) { tune = t; start(); }).catch(function () {});
  }
  function start() {
    if (!on || music || document.hidden) return;
    music = ctx.createBufferSource();
    music.buffer = tune; music.loop = true;
    music.connect(master); music.start();
  }
  function halt() { if (music) { music.stop(); music.disconnect(); music = null; } }

  function build() {
    ctx = new AC();
    master = ctx.createGain();
    master.gain.value = 0;
    master.connect(ctx.destination);
    fx = ctx.createGain();
    fx.gain.value = 1;
    fx.connect(ctx.destination);
  }

  // A soft note: never a click, it swells in and rings away.
  function tone(freq, at, dur, vol, attack) {
    var o = ctx.createOscillator(), g = ctx.createGain();
    o.type = 'sine'; o.frequency.value = freq;
    g.gain.setValueAtTime(0.0001, at);
    g.gain.exponentialRampToValueAtTime(vol, at + (attack || 0.02));
    g.gain.exponentialRampToValueAtTime(0.0001, at + dur);
    o.connect(g); g.connect(fx); o.start(at); o.stop(at + dur + 0.05);
  }
  function tap() { var t = ctx.currentTime; tone(523.25, t, 0.32, 0.05, 0.012); tone(784, t, 0.24, 0.018, 0.012); }
  function chime() { var t = ctx.currentTime; tone(659.25, t, 3.2, 0.06, 0.03); tone(987.77, t + 0.22, 3.2, 0.05, 0.03); tone(1318.5, t + 0.44, 3.4, 0.035, 0.03); }

  // iPhone: with the silent switch on, Safari mutes Web Audio unless the page
  // is also playing media. A looping, silent <audio> (and, on newer Safari,
  // the audio session set to playback) lets the sound through, as a video would.
  // Only there: on Android it would only be one more thing playing.
  var keepAlive = null;
  var apple = /iP(hone|ad|od)/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  function unmuteIOS() {
    if (!apple) return;
    try { if (navigator.audioSession) navigator.audioSession.type = 'playback'; } catch (e) {}
    if (!keepAlive) {
      var n = 4410, b = new ArrayBuffer(44 + n * 2), v = new DataView(b);
      function str(o, x) { for (var i = 0; i < x.length; i++) v.setUint8(o + i, x.charCodeAt(i)); }
      str(0, 'RIFF'); v.setUint32(4, 36 + n * 2, true); str(8, 'WAVEfmt '); v.setUint32(16, 16, true); v.setUint16(20, 1, true);
      v.setUint16(22, 1, true); v.setUint32(24, 44100, true); v.setUint32(28, 88200, true); v.setUint16(32, 2, true);
      v.setUint16(34, 16, true); str(36, 'data'); v.setUint32(40, n * 2, true);
      keepAlive = new Audio(URL.createObjectURL(new Blob([b], { type: 'audio/wav' })));
      keepAlive.loop = true; keepAlive.setAttribute('playsinline', '');
    }
    keepAlive.play().catch(function () {});
  }

  function set(want) {
    if (!ctx) build();
    on = want;
    if (on) unmuteIOS(); else if (keepAlive) keepAlive.pause();
    if (ctx.state === 'suspended') ctx.resume();
    var t = ctx.currentTime;
    master.gain.cancelScheduledValues(t);
    master.gain.setValueAtTime(master.gain.value, t);
    master.gain.linearRampToValueAtTime(on ? LEVEL : 0, t + (on ? 3 : 0.8));
    btn.setAttribute('aria-pressed', String(on));
    btn.classList.toggle('on', on);
    btn.querySelector('span').textContent = on ? 'Sound on' : 'Sound';
    clearTimeout(stopping);
    if (on) play();
    else stopping = setTimeout(halt, 900);
  }
  btn.addEventListener('click', function () { set(!on); });

  // The app's sounds follow the sale, step by step.
  var steps = Array.prototype.slice.call(document.querySelectorAll('.steps-list .step'));
  var last = -1;
  if (steps.length) {
    new MutationObserver(function () {
      var i = steps.findIndex(function (s) { return s.classList.contains('on'); });
      if (i === last || i < 0) return;
      last = i;
      if (!on) return;
      if (i === steps.length - 1) chime(); else tap();
    }).observe(document.querySelector('.steps-list'), { attributes: true, subtree: true, attributeFilter: ['class'] });
  }

  // Quiet when the tab is hidden.
  document.addEventListener('visibilitychange', function () {
    if (!ctx || !on) return;
    if (document.hidden) { ctx.suspend(); if (keepAlive) keepAlive.pause(); } else { ctx.resume(); if (apple) unmuteIOS(); play(); }
  });

  // The way in, as vesopasoftware.com does it: once a visit, a short welcome
  // asks for sound, because only a click may start it. Since 2026-12-18 the
  // Vesopa V draws itself first (the mark's three strokes: the left, the right,
  // then the lime), and admin.vesopa.com > Websites can switch the whole way in
  // off (js/switches.js). Either button lets the page in; the headline rises
  // after, so it isn't spent behind the welcome.
  var asked = false;
  try { asked = sessionStorage.getItem('go-sound-asked') === '1'; } catch (e) {}
  var root = document.documentElement;
  if (asked || !btn.closest('header') || root.classList.contains('no-intro')) return;
  var w = document.createElement('div');
  w.className = 'welcome';
  w.setAttribute('role', 'dialog');
  w.setAttribute('aria-label', 'Welcome to Vesopa Go');
  w.innerHTML = '<div class="welcome-in">'
    + '<div class="v-mark" aria-hidden="true"><span class="v-ring"></span><span class="v-ring two"></span>'
    + '<svg viewBox="10 14 44 36"><g fill-rule="evenodd">'
    + '<path class="v-a" pathLength="1" d="M21.409,18.750L13.440,18.750L27.864,45.250L35.832,45.250Z"/>'
    + '<path class="v-b" pathLength="1" d="M35.384,32.004L43.352,32.004L50.560,18.750L42.591,18.750Z"/>'
    + '<path class="v-c" pathLength="1" d="M35.384,32.004L28.168,45.250L36.136,45.250L43.352,32.004Z"/>'
    + '</g></svg></div>'
    + '<p class="welcome-name">Vesopa <b>Go</b></p>'
    + '<p class="welcome-tag">Now on Google Play</p>'
    + '<div class="welcome-ask"><p class="welcome-t">Best with sound.</p>'
    + '<p class="welcome-s">Soft, calm music plays quietly under this page. Turn it off any time.</p>'
    + '<div class="welcome-go"><button type="button" class="btn primary" data-sound="1">Enter with sound</button>'
    + '<button type="button" class="btn ghost" data-sound="0">Enter quietly</button></div></div></div>';
  document.body.appendChild(w);
  root.classList.add('welcoming');
  requestAnimationFrame(function () { w.classList.add('shown'); });

  function leave(withSound) {
    if (w.classList.contains('gone')) return;
    if (withSound) {
      try { sessionStorage.setItem('go-sound-asked', '1'); } catch (er) {}
      set(true);
      chime();
    } else if (withSound === false) {
      try { sessionStorage.setItem('go-sound-asked', '1'); } catch (er) {}
    }
    // replay the headline's rise for the visitor, now that they can see it
    root.classList.add('snap');
    root.classList.remove('ready');
    void root.offsetWidth;
    root.classList.remove('snap', 'welcoming');
    w.classList.remove('shown');
    w.classList.add('gone');
    setTimeout(function () { root.classList.add('ready'); }, 120);
    setTimeout(function () { w.remove(); }, 900);
  }

  w.addEventListener('click', function (e) {
    var b = e.target.closest('button[data-sound]');
    if (b) leave(b.getAttribute('data-sound') === '1');
  });
  document.addEventListener('keydown', function esc(e) {
    if (e.key !== 'Escape') return;
    document.removeEventListener('keydown', esc);
    leave(false);
  });

  // The V draws while admin's answer comes; switched off, the page opens.
  (window.goSwitches || Promise.resolve({ intro: true })).then(function (s) {
    if (s && s.intro === false) { leave(null); return; }
    w.classList.add('asking');
    var first = w.querySelector('[data-sound="1"]');
    setTimeout(function () { first.focus({ preventScroll: true }); }, 1700);
  });
})();
