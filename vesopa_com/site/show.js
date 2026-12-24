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
  var $ = function (id) { return document.getElementById(id); };
  var still = matchMedia('(prefers-reduced-motion: reduce)').matches;
  var size = Math.max(innerWidth, innerHeight * (innerWidth < innerHeight ? 1.2 : 1)) * Math.min(devicePixelRatio || 1, 2) > 1500 ? 1080 : 720;
  if (navigator.connection && (navigator.connection.saveData || /2g/.test(navigator.connection.effectiveType || ''))) size = 720;
  var vids = [$('va'), $('vb')], front = 0, at = -1, held = false, t0 = 0, spent = 0, LONG = 6, refused = false;
  var ticks = [], words = document.querySelector('.words'), view = $('view'), show = $('show');

  R.forEach(function (r, i) {
    var b = document.createElement('button'); b.type = 'button'; b.setAttribute('aria-label', 'Scene ' + (i + 1) + ': ' + r[1]);
    b.appendChild(document.createElement('i')); b.addEventListener('click', function () { go(i); }); $('ticks').appendChild(b); ticks.push(b.firstChild);
    var c = document.createElement('a'); c.className = 'card'; c.href = r[4]; c.style.setProperty('--at', r[5] + '%');
    c.innerHTML = '<img loading="lazy" alt="" width="640" height="400"><b></b><span></span><em></em>';
    c.children[0].src = '/film/' + r[0] + '-s.jpg'; c.children[1].textContent = r[1]; c.children[2].textContent = r[2]; c.children[3].textContent = r[3]; $('grid').appendChild(c);
  });

  // ---- Sound ---------------------------------------------------------------------
  // Phones and browsers give none until somebody asks for it, so there is a button.
  // Two players, both opened by that one tap: iOS then lets each be used again.
  var ears = [new Audio(), new Audio()], ear = 0, loud = false, now = null, bell = $('sound');
  function src(e, name) { var u = '/film/' + name + '.m4a'; if (e.dataset.n !== name) { e.dataset.n = name; e.src = u; e.load(); } }
  /** Plays name from `from` seconds; what sounded before stops. */
  function sound(name, from, loop) {
    now = name ? { name: name, at: performance.now() - (from || 0) * 1000, loop: !!loop } : null;
    ears[ear].pause();
    if (!loud || !name) return;
    ear ^= 1; var e = ears[ear]; src(e, name); e.loop = !!loop;
    var go = function () { try { if (!loop || from) e.currentTime = from || 0; } catch (x) { /* not yet */ } };
    go(); e.play().then(function () { if (!now || now.name !== name) e.pause(); }).catch(function () {});
  }
  function soon(name) { if (loud) src(ears[ear ^ 1], name); }
  function label() { bell.textContent = loud ? 'Mute' : 'Sound on'; bell.setAttribute('aria-pressed', String(loud)); bell.classList.toggle('off', !loud); }
  bell.addEventListener('click', function () {
    loud = !loud; label();
    if (!loud) { ears.forEach(function (e) { e.pause(); }); return; }
    var other = ears[ear]; src(other, 'tick'); other.muted = true; other.play().then(function () { if (other !== ears[ear]) { other.pause(); } other.muted = false; }).catch(function () { other.muted = false; });
    if (at >= 0) sound(R[at][0], spent); else if (now) sound(now.name, now.loop ? 0 : (performance.now() - now.at) / 1000, now.loop);
  });
  label();

  function ready(v, i) {
    var src = '/film/' + R[i][0] + '-' + size + '.mp4';
    if (v.dataset.src === src) return;
    v.dataset.src = src; v.style.setProperty('--at', R[i][5] + '%'); v.style.backgroundImage = 'url(/film/' + R[i][0] + '.jpg)'; v.poster = '/film/' + R[i][0] + '.jpg'; v.preload = 'auto'; v.src = src;
  }

  function go(i) {
    at = (i + R.length) % R.length;
    var r = R[at], v = vids[front ^= 1], o = vids[front ^ 1];
    ready(v, at); try { v.currentTime = 0; } catch (e) { /* not loaded yet */ }
    v.classList.add('on'); o.classList.remove('on'); setTimeout(function () { if (o === vids[front]) return; o.pause(); ready(o, (at + 1) % R.length); }, 560);
    $('name').textContent = r[1]; $('line').textContent = r[2]; view.href = r[4]; view.children[0].textContent = view.children[1].textContent = r[3];
    words.classList.remove('in'); void words.offsetWidth; words.classList.add('in');
    ticks.forEach(function (t, k) { t.style.setProperty('--p', k < at ? 1 : 0); });
    spent = 0; t0 = performance.now(); view.style.setProperty('--p', 0);
    document.documentElement.classList.add('showing'); if (!held && !still) { sound(r[0], 0); setTimeout(function () { soon(R[(at + 1) % R.length][0]); }, 1500); } else sound(null);
    if (!held && !still) { refused = false; var p = v.play(); if (p) p.catch(function (e) { if (e && e.name === 'NotAllowedError') refused = true; }); } // the still picture stays, the clock goes on
  }

  // The scene's own clock: the film's when it runs, the wall's when the browser will not play it.
  function beat(now) {
    requestAnimationFrame(beat);
    if (at < 0 || still) { t0 = now; return; }
    if (held || away || document.hidden) { t0 = now; return; }
    var v = vids[front], run = !v.paused && v.readyState > 2, waits = !refused && v.readyState < 3 && !v.error && now - t0 < 5000 && spent === 0;
    if (waits) return;
    if (run) spent = v.currentTime; else spent += Math.min(.1, (now - t0) / 1000);
    t0 = now;
    var p = Math.min(1, spent / (LONG - .08)); view.style.setProperty('--p', p); ticks[at].style.setProperty('--p', p);
    if (p >= 1 || v.ended) go(at + 1);
  }

  function hold(on) {
    held = on; $('hold').textContent = on ? 'Play' : 'Pause'; $('hold').setAttribute('aria-pressed', String(on));
    if (on) { vids[front].pause(); ears[ear].pause(); } else { t0 = performance.now(); vids[front].play().catch(function () {}); if (at >= 0) sound(R[at][0], spent); }
  }
  $('hold').addEventListener('click', function () { if (still) { go(at + 1); return; } hold(!held); });
  if (still) $('hold').textContent = 'Next';
  document.addEventListener('keydown', function (e) {
    if (document.querySelector('.vo') || e.altKey || e.ctrlKey || e.metaKey) return;
    if (e.key === 'ArrowRight') go(at + 1); else if (e.key === 'ArrowLeft') go(at - 1);
  });
  document.addEventListener('visibilitychange', function () {
    if (document.hidden) { ears[ear].pause(); return; }
    if (at >= 0 && !held && !away && !still) sound(R[at][0], spent); else if (at < 0 && now) sound(now.name, now.loop ? 0 : (performance.now() - now.at) / 1000, now.loop);
  });
  var x0 = null, away = false;
  show.addEventListener('touchstart', function (e) { x0 = e.touches[0].clientX; }, { passive: true });
  show.addEventListener('touchend', function (e) { if (x0 === null) return; var d = e.changedTouches[0].clientX - x0; x0 = null; if (Math.abs(d) > 60) go(at + (d < 0 ? 1 : -1)); }, { passive: true });
  if ('IntersectionObserver' in window) new IntersectionObserver(function (e) {
    var seen = e[0].isIntersecting; if (at < 0 || still || held) return;
    if (seen) { t0 = performance.now(); vids[front].play().catch(function () {}); if (away) sound(R[at][0], spent); } else { vids[front].pause(); ears[ear].pause(); }
    away = !seen;
  }, { threshold: .15 }).observe(show);

  $('again').addEventListener('click', function () { scrollTo({ top: 0 }); if (!still) hold(false); vids[front].pause(); at = -1; document.documentElement.classList.remove('showing'); open(); });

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
        if (left <= 10 && !still) { if (!box.classList.contains('lit')) sound('last', Math.max(0, 10 - ms / 1000)); box.classList.add('lit'); }
        else if (!still && (!now || now.name !== 'tick')) sound('tick', 0, true);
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
    var greet = function () { ready(vids[1], 0); if (!still) setTimeout(function () { if (at < 0) sound('open', 0); }, 0); if (window.VesopaOpening && !still) window.VesopaOpening.play({ go: 'See our 2026', last: 'Our 2026, in ten short scenes', onEnd: start }); else start(); };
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

  requestAnimationFrame(beat);
  var ask = /[?&]scene=(\d+)/.exec(location.search);
  if (ask) go(Number(ask[1]) - 1);
  else Promise.race([clockRight(), new Promise(function (ok) { setTimeout(ok, 900); })]).then(open);
}());
