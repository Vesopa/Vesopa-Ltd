/* vesopa.com: the Christmas opening, then ten scenes one after the other. The
   button under each scene fills while it plays, and leads to what it shows. */
(function () {
  'use strict';
  var R = [
    ['r1', 'Vesopa EPOS', 'A round on the till in a couple of taps.', 'View Vesopa EPOS', 'https://vesopaepos.com/', 49],
    ['r2', 'Vesopa Display', 'Customers watch their bill add up, and see their points.', 'View Vesopa Display', 'https://vesopaepos.com/download#display', 54],
    ['r3', 'Card payments', 'The till sends the total to the Dojo machine. Nobody types it twice.', 'View Dojo payments', 'https://vesopaepos.com/dojo-compatible-epos', 58],
    ['r4', 'Vesopa Kitchen', 'The order is in the kitchen before the waiter has turned round.', 'View Vesopa Kitchen', 'https://vesopaepos.com/download#kitchen', 13],
    ['r5', 'Vesopa Go', 'The whole till, in a waiter’s hand.', 'View Vesopa Go', 'https://go.vesopa.com/', 42],
    ['r6', 'Vesopa Reader', 'Coming next: one tap of their card, and their points are on the bill.', 'View Vesopa Reader', 'https://play.vesopa.com/#reader', 48],
    ['r7', 'Vesopa Play', 'Change the song, or see the orders, on an Echo Show. In testing today.', 'View Vesopa Play', 'https://play.vesopa.com/', 42],
    ['r8', 'Tap to Pay', 'The iPad asks, and the customer pays on the phone itself. On Android today.', 'View Tap to Pay', 'https://go.vesopa.com/#pay', 50],
    ['r9', 'Vesopa Express', 'Customers order for themselves, and skip the queue.', 'View Vesopa Express', 'https://vesopaepos.com/download#express', 55],
    ['r10', 'Your own members’ app', 'Pontardawe RFC’s card, points and news, in every member’s pocket.', 'View the members’ app', 'https://vesopasoftware.com/apps/pontardawe-rfc', 50]
  ];
  // What the voice says, and when (seconds into the scene): the words come up as they are spoken,
  // and so they are there for whoever watches without sound. Then the label for what just happened.
  var SAY = {
    r1: [[[0.35, 2.7, "On the till, it's a couple of taps."], [2.95, 3.79, "And it's on the bill."]], [2.85, "On the bill at once"]],
    r2: [[[0.35, 2.29, "Customers see every item."], [2.37, 3.1, "One tap,"], [3.18, 4.13, "and their points are there."]], [2.6, "Ceri Morgan, 1,240 points"]],
    r3: [[[0.3, 1.8, "The till sends the total."], [1.88, 3.23, "They tap their card."], [3.31, 3.68, "Paid."]], [3.25, "Paid, £14.90"]],
    r4: [[[0.3, 1.21, "In the kitchen,"], [1.45, 2.47, "one touch,"], [2.55, 3.39, "and the order's done."]], [2.05, "Order 14 is done"]],
    r5: [[[0.35, 2.04, "This is Vesopa Go."], [2.35, 4.45, "Your whole till, in your hand."]], [3.4, "Halloumi Sticks, added"]],
    r6: [[[0.3, 2.9, "Coming next, the Vesopa Reader."], [2.98, 5.14, "One tap, and you know who's at the bar."]], [3.5, "Member found"]],
    r7: [[[0.25, 1.43, "Want another song?"], [1.51, 2.22, "Just touch it."]], [2.0, "Now playing: Sosban Fach"]],
    r8: [[[0.35, 1.58, "No card machine?"], [1.8, 2.98, "They pay on your phone."], [3.62, 4.04, "Done."]], [3.65, "Payment complete"]],
    r9: [[[0.35, 1.02, "Hungry?"], [1.25, 2.76, "Order for yourself."], [3.0, 3.86, "And skip the queue."]], [2.3, "Crispy Chicken Burger"]],
    r10: [[[0.45, 2.8, "And your members get an app of their own."]], [2.95, "Card, points and visits"]]
  };
  var $ = function (id) { return document.getElementById(id); };
  var still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  var size = Math.max(innerWidth, innerHeight * (innerWidth < innerHeight ? 1.2 : 1)) * Math.min(devicePixelRatio || 1, 2) > 1500 ? 1080 : 720;
  if (navigator.connection && (navigator.connection.saveData || /2g/.test(navigator.connection.effectiveType || ''))) size = 720;
  var vids = [$('va'), $('vb')], front = 0, at = -1, held = false, t0 = 0, spent = 0, LONG = 6, refused = false, moving = false, away = false, solo = false;
  var ticks = [], words = document.querySelector('.words'), view = $('view'), show = $('show');

  R.forEach(function (r, i) {
    var b = document.createElement('button'); b.type = 'button'; b.setAttribute('aria-label', 'Scene ' + (i + 1) + ': ' + r[1]);
    b.appendChild(document.createElement('i')); b.addEventListener('click', function () { go(i); }); $('ticks').appendChild(b); ticks.push(b.firstChild);
    var c = document.createElement('a'); c.className = 'card'; c.href = r[4]; c.style.setProperty('--at', r[5] + '%');
    c.innerHTML = '<img loading="lazy" alt="" width="640" height="400"><b></b><span></span><em></em>';
    c.children[0].src = '/film/' + r[0] + '-s.jpg?v=8'; c.children[1].textContent = r[1]; c.children[2].textContent = r[2]; c.children[3].textContent = r[3]; $('grid').appendChild(c);
  });

  // ---- Sound ---------------------------------------------------------------------
  // Phones and browsers give none until somebody touches the page. The first touch
  // anywhere opens it, and the button says so. One sound engine plays every piece,
  // ready in memory, and follows the film's own clock: never a player of its own per
  // scene, which iPhones and iPads stop between scenes.
  var AC = window.AudioContext || window.webkitAudioContext, ctx = null, want = null, tune = null, quiet = false, bufs = {}, tries = {}, bell = $('sound'), hum = null;
  try { ctx = AC ? new AC() : null; } catch (e) { ctx = null; }
  function fetched(name) {
    if (!ctx || bufs[name] || (tries[name] || 0) > 2) return;
    bufs[name] = 'on its way'; tries[name] = (tries[name] || 0) + 1;
    fetch('/film/' + name + '.m4a?v=8').then(function (r) { if (!r.ok) throw r.status; return r.arrayBuffer(); }).then(function (a) {
      return new Promise(function (ok, no) { var p = ctx.decodeAudioData(a, ok, no); if (p && p.then) p.then(ok, no); });
    }).then(function (b) { bufs[name] = b; }).catch(function () { bufs[name] = null; });
  }
  function on() { return !!ctx && !quiet && ctx.state === 'running'; }
  /** One thing sounding at a time, held to where it should be: the voice closely, the music loosely. */
  function lane(slack, soft) {
    var live = null;
    function drop(slow) {
      if (!live) return;
      var l = live, t = ctx.currentTime, f = slow || soft; live = null;
      try { l.vol.gain.cancelScheduledValues(t); l.vol.gain.setValueAtTime(l.vol.gain.value, t); l.vol.gain.linearRampToValueAtTime(0, t + f); l.node.stop(t + f + .02); } catch (e) { /* over already */ }
    }
    return {
      drop: drop,
      /** How far into the piece it is, or null. */
      place: function () { return live && !live.over ? ctx.currentTime - live.base : null; },
      follow: function (want) {
        var t = want && on() && !document.hidden && !solo ? want.at() : null;
        if (t === null) { drop(); return; }
        if (t < 0) return;                                   // between two scenes: it plays on
        var b = bufs[want.name]; if (!b || !b.duration) { if (live && live.name !== want.name) drop(); fetched(want.name); return; }
        if (live && live.name === want.name) { if (want.loop || live.over || Math.abs(ctx.currentTime - live.base - t) < slack) return; }
        if (!want.loop && t > b.duration - .05) return;
        drop(live && live.name === 'last' ? .7 : 0);
        // Wireless headphones are late: they are given the sound that much earlier.
        var late = Math.min(.35, ctx.outputLatency || 0), from = Math.max(0, want.loop ? t % b.duration : t + late), n = ctx.createBufferSource(), v = ctx.createGain(), c = ctx.currentTime;
        if (from >= b.duration) return;
        n.buffer = b; n.loop = !!want.loop; v.gain.setValueAtTime(0, c); v.gain.linearRampToValueAtTime(1, c + Math.max(.012, soft * .6)); n.connect(v); v.connect(ctx.destination);
        var l = live = { name: want.name, node: n, vol: v, base: c - t }; n.onended = function () { l.over = true; }; n.start(0, from);
      }
    };
  }
  var voice = lane(.11, .03), score = lane(.45, .4), OPEN = 10.15; // the score is one piece: the opening, then the ten scenes
  /** Every frame: is the right piece sounding, at the right place? */
  function follow() { voice.follow(want); score.follow(tune); }
  /** Names the piece, and a function that says how many seconds into it we are (null: silence for now). */
  function sound(name, at, loop) { want = name ? { name: name, at: at, loop: !!loop } : null; if (name) fetched(name); }
  function since(from) { var t = performance.now(); return function () { return (performance.now() - t) / 1000 + (from || 0); }; }
  function label() {
    if (!ctx) { bell.hidden = true; return; }
    var yes = on(); bell.classList.toggle('off', !yes); bell.lastElementChild.textContent = yes ? 'Mute' : 'Tap for sound'; bell.setAttribute('aria-label', yes ? 'Mute the sound' : 'Turn the sound on');
  }
  /** Only inside a touch, a click or a key. */
  function wake() {
    if (!ctx) return;
    quiet = false;
    // An iPhone or iPad set to silent still plays a film's sound: this says that it is one.
    try { if (navigator.audioSession) navigator.audioSession.type = 'playback'; else if (/iP(hone|ad|od)|Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1) { hum = hum || new Audio('/film/none.m4a'); hum.loop = true; var h = hum.play(); if (h) h.catch(function () {}); } } catch (e) { /* older: as it is */ }
    try { var n = ctx.createBufferSource(); n.buffer = ctx.createBuffer(1, 1, 22050); n.connect(ctx.destination); n.start(0); } catch (e) { /* no matter */ }
    var p = ctx.resume(); if (p && p.then) p.then(label, label);
  }
  if (ctx) ctx.onstatechange = label;
  bell.addEventListener('click', function () { if (on()) { quiet = true; voice.drop(); score.drop(.1); if (hum) hum.pause(); ctx.suspend(); label(); } else wake(); });
  ['touchend', 'pointerup', 'click', 'keydown'].forEach(function (k) {
    document.addEventListener(k, function (e) { if (ctx && !quiet && ctx.state !== 'running' && e.key !== 'Escape' && !bell.contains(e.target)) wake(); }, true);
  });
  label();

  function ready(v, i) {
    var src = '/film/' + R[i][0] + '-' + size + '.mp4?v=8';
    if (v.dataset.src === src) return;
    v.dataset.src = src; v.style.setProperty('--at', R[i][5] + '%'); v.style.backgroundImage = 'url(/film/' + R[i][0] + '.jpg?v=8)'; v.poster = '/film/' + R[i][0] + '.jpg?v=8'; v.preload = 'auto'; v.src = src;
  }

  // ---- The words, as they are spoken -------------------------------------------------
  var heard = [], chip = $('chip'), chipAt = 99;
  function write(n) {
    var line = $('line'), s = SAY[n]; line.textContent = ''; heard = [];
    s[0].forEach(function (f, k) {
      var w = f[2].split(' '), each = Math.max(.05, (f[1] - f[0]) / w.length);
      w.forEach(function (x, j) {
        var e = document.createElement('span'); e.className = k && k === s[0].length - 1 ? 'sw key' : 'sw'; e.textContent = x;
        line.appendChild(e); line.appendChild(document.createTextNode(' ')); heard.push([f[0] + j * each - .06, e]);
      });
    });
    chip.classList.remove('on'); chip.textContent = s[1][1]; chipAt = s[1][0];
    if (still) said(99);
  }
  function said(t) {
    while (heard.length && heard[0][0] <= t) heard.shift()[1].classList.add('on');
    if (t >= chipAt) { chipAt = 99; chip.classList.add('on'); }
  }

  function go(i) {
    at = (i + R.length) % R.length;
    var r = R[at], v = vids[front ^= 1], o = vids[front ^ 1];
    ready(v, at); try { v.currentTime = 0; } catch (e) { /* not loaded yet */ }
    v.classList.add('on'); o.classList.remove('on'); setTimeout(function () { if (o === vids[front]) return; o.pause(); ready(o, (at + 1) % R.length); }, 560);
    $('name').textContent = r[1]; view.href = r[4]; view.children[0].textContent = view.children[1].textContent = r[3];
    words.classList.remove('in'); void words.offsetWidth; words.classList.add('in');
    ticks.forEach(function (t, k) { t.style.setProperty('--p', k < at ? 1 : 0); });
    spent = 0; t0 = performance.now(); view.style.setProperty('--p', 0);
    document.documentElement.classList.add('showing'); moving = false; write(r[0]); if (still) { sound(null); tune = null; } else { sound(r[0], function () { return moving && !held && !away ? spent : null; }); tune = { name: 'score', at: function () { return held || away ? null : moving ? OPEN + at * LONG + spent : -1; } }; setTimeout(function () { fetched(R[(at + 1) % R.length][0]); }, 900); }
    if (!held && !still) { refused = false; var p = v.play(); if (p) p.catch(function (e) { if (e && e.name === 'NotAllowedError') refused = true; }); } // the still picture stays, the clock goes on
  }

  // The scene's own clock: the film's when it runs, the wall's when the browser will not play it.
  function beat(now) {
    requestAnimationFrame(beat); run(now); follow();
  }
  function run(now) {
    if (at < 0 || still) { t0 = now; return; }
    if (held || away || document.hidden) { t0 = now; return; }
    var v = vids[front], runs = !v.paused && v.readyState > 2, waits = !refused && v.readyState < 3 && !v.error && now - t0 < 5000 && spent === 0;
    if (waits) return;
    moving = true; if (runs) spent = v.currentTime; else spent += Math.min(.1, (now - t0) / 1000);
    t0 = now;
    var p = Math.min(1, spent / (LONG - .08)); view.style.setProperty('--p', p); ticks[at].style.setProperty('--p', p);
    said(spent);
    // The music sets the pace while it sounds, so that every scene changes on the beat.
    var m = score.place(), end = OPEN + (at + 1) * LONG;
    if (m !== null && Math.abs(m - end + LONG - spent) < .7 ? m >= end - .03 : p >= 1 || v.ended) go(at + 1);
  }

  function hold(on) {
    held = on; $('hold').textContent = on ? 'Play' : 'Pause'; $('hold').setAttribute('aria-pressed', String(on));
    if (on) vids[front].pause(); else { t0 = performance.now(); vids[front].play().catch(function () {}); }
  }
  $('hold').addEventListener('click', function () { if (still) { go(at + 1); return; } hold(!held); });
  if (still) $('hold').textContent = 'Next';
  document.addEventListener('keydown', function (e) {
    if (document.querySelector('.vo') || e.altKey || e.ctrlKey || e.metaKey) return;
    if (e.key === 'ArrowRight') go(at + 1); else if (e.key === 'ArrowLeft') go(at - 1);
  });
  // Back from another app or a phone call: the sound was put to sleep, and wakes with the page.
  document.addEventListener('visibilitychange', function () { if (document.hidden) follow(); else if (ctx && !quiet && !bell.classList.contains('off')) ctx.resume(); });
  var x0 = null;
  show.addEventListener('touchstart', function (e) { x0 = e.touches[0].clientX; }, { passive: true });
  show.addEventListener('touchend', function (e) { if (x0 === null) return; var d = e.changedTouches[0].clientX - x0; x0 = null; if (Math.abs(d) > 60) go(at + (d < 0 ? 1 : -1)); }, { passive: true });
  if ('IntersectionObserver' in window) new IntersectionObserver(function (e) {
    var seen = e[0].isIntersecting; if (at < 0 || still || held) return;
    if (seen) { t0 = performance.now(); vids[front].play().catch(function () {}); } else vids[front].pause();
    away = !seen;
  }, { threshold: .15 }).observe(show);

  // The film in one piece has its own sound: the show above keeps quiet while it plays.
  var whole = $('whole');
  whole.addEventListener('play', function () { solo = true; }); ['pause', 'ended'].forEach(function (k) { whole.addEventListener(k, function () { solo = false; }); });

  $('again').addEventListener('click', function () { scrollTo({ top: 0 }); if (!still) hold(false); vids[front].pause(); at = -1; want = tune = null; document.documentElement.classList.remove('showing'); open(); });

  // ---- Tick, tick ... ------------------------------------------------------------
  // Until Christmas Day begins in the UK a clock runs down to it; at 0:00 the
  // bauble bursts and the show begins. Later visitors get its last five seconds.
  var DAY = Date.UTC(2026, 11, 25), skew = 0;
  var time = function () { return Date.now() + skew; };

  var LIT = 1.6; // seconds into the film of the bauble at which it bursts

  function countdown(to, then) {
    var box = $('clock'), n = $('left'), v = $('burst'), last = null, playing = false, gone = false, root = document.documentElement;
    box.hidden = false; v.preload = 'auto';
    // iOS fetches no picture before a film is played or sought in: this asks for the first one.
    v.onloadedmetadata = function () { if (!playing) try { v.currentTime = .001; } catch (e) { /* the still is there */ } };
    v.load(); root.classList.add('ticking');
    function finish() {
      if (gone) return; gone = true; root.classList.remove('ticking'); then();
      box.classList.add('gone'); setTimeout(function () { box.hidden = true; box.classList.remove('gone', 'lit', 'bang'); v.pause(); }, 900);
    }
    (function tick() {
      var ms = to() - time(), left = Math.max(0, Math.ceil(ms / 1000));
      if (left !== last) {
        last = left;
        var h = Math.floor(left / 3600), m = Math.floor(left / 60) % 60, c = left % 60;
        // The last ten are counted on the bauble itself.
        if (left <= 10 && !still) { if (!box.classList.contains('lit')) sound('last', function () { return Math.max(0, 10 - (to() - time()) / 1000); }); box.classList.add('lit'); }
        else if (!still && (!want || want.name !== 'tick')) sound('tick', since(2 - ms / 1000 % 2), true);
        n.textContent = left <= 10 && !still ? String(left || '') : (h ? h + ':' + (m < 10 ? '0' : '') : '') + m + ':' + (c < 10 ? '0' : '') + c;
        n.classList.remove('t'); void n.offsetWidth; n.classList.add('t');
      }
      // It is set going so that it bursts as the clock says 0:00.
      if (!playing && !still && ms <= LIT * 1000) { playing = true; try { v.currentTime = Math.max(0, LIT - ms / 1000); } catch (e) { /* not there: no bauble */ } v.play().catch(function () { box.classList.add('nofilm'); }); }
      if (ms <= 0) { box.classList.add('bang'); setTimeout(finish, still ? 0 : 1500); return; }
      setTimeout(tick, 40);
    }());
  }

  function open() {
    var start = function () { go(0); };
    var greet = function () { ready(vids[1], 0); if (!still) setTimeout(function () { if (at < 0) { sound('open', since(0)); tune = { name: 'score', at: want.at }; } }, 0); if (window.VesopaOpening && !still) window.VesopaOpening.play({ go: 'See our 2026', last: 'Our 2026, in ten short scenes', onEnd: start }); else start(); };
    var early = time() < DAY && !/[?&]now=1/.test(location.search);
    $('clock').classList.toggle('eve', early);
    if (early) { countdown(function () { return DAY; }, greet); return; }
    if (still) { greet(); return; }
    var five = Date.now() + 5000; countdown(function () { return five + skew; }, greet);
  }

  // The visitor's clock may be wrong: the server's is asked, and used when they differ by more than two seconds.
  function clockRight() {
    var t = Date.now();
    return fetch('/favicon.svg?t=' + t, { method: 'HEAD', cache: 'no-store' }).then(function (r) {
      var d = Date.parse(r.headers.get('Date') || ''); if (d) { var off = d + 500 - (t + Date.now()) / 2; if (Math.abs(off) > 2000) skew = off; }
    }).catch(function () {});
  }

  ['last', 'open', 'score', 'r1'].forEach(fetched);
  requestAnimationFrame(beat);
  var ask = /[?&]scene=(\d+)/.exec(location.search);
  if (ask) go(Number(ask[1]) - 1);
  else Promise.race([clockRight(), new Promise(function (ok) { setTimeout(ok, 900); })]).then(open);
}());
