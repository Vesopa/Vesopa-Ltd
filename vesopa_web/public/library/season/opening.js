/*
 * The Christmas opening: ten seconds of "Merry Christmas" before a page, with a
 * button along the foot that fills from the left, in Vesopa Lime and then in the
 * colours of Christmas, and Skip (owner, 2026-12-24). CANONICAL COPY:
 * shared/season/opening.js, beside season.js, which loads it for vesopaepos.com
 * and vesopasoftware.com; vesopa.com loads it itself, before its reels.
 *
 * VesopaOpening.play({ go, href, onEnd }) shows it: `go` is the button's words,
 * `href` where they lead (none: on into the page). Escape, Skip and the button
 * end it at once. It moves nothing on the page underneath.
 *
 * Not for anyone who asks for less motion.
 */
(function () {
  'use strict';
  if (window.VesopaOpening) return;
  var me = document.currentScript, BASE = me ? me.src.replace(/[^/]*$/, '') : '/season/';
  var LONG = 10000;
  var cy = /^cy/i.test(document.documentElement.lang || '');
  var WORD = '<path d="M96.53,153.62l-0.08,0.08l0,0l-8.12,8.12v0.14v4.36v7.8v4.28l8.34,8.34l0,0.01h30.19v-8.34H96.67v-4.29h21.85l8.34-8.34v-3.82v-8.26v-0.08H96.53z M118.53,166.31H96.67v-4.36h21.85V166.31z"/><polygon points="169.76,161.76 169.76,153.42 139.57,153.42 139.43,153.42 139.41,153.46 131.24,161.63 131.24,161.76 131.24,165.63 131.59,165.99 131.59,165.99 139.57,173.97 161.43,173.97 161.43,178.21 131.24,178.21 131.24,186.54 161.43,186.54 169.76,178.21 169.76,178.21 169.76,173.97 161.78,165.99 161.43,165.99 139.57,165.99 139.57,161.76"/><path d="M204.08,153.42h-21.85l-8.34,8.34v16.45l8.34,8.34h21.85l8.34-8.34v-16.45L204.08,153.42z M182.23,178.21v-16.45h21.85v16.45H182.23z"/><path d="M246.96,153.42h-21.98h-5.05h-3.29v33.12h8.34v-8.44h21.98h0.35l7.92-7.92l0.06,0.02v-8.44L246.96,153.42z M224.97,170.18v-8.42h21.98v8.42H224.97z"/><polygon points="267.45,153.42 259.12,161.76 259.12,178.21 267.45,186.54 280.97,186.54 289.3,178.21 267.45,178.21 267.45,161.76 289.3,161.76 289.3,178.21 289.3,186.54 297.64,186.54 297.64,178.21 297.64,161.76 297.64,153.42"/>';
  var V = '<polygon class="v" points="52.47,153.42 42.52,153.42 60.53,186.51 70.48,186.51"/><polygon class="v" points="69.92,169.97 79.87,169.97 88.87,153.42 78.92,153.42"/><polygon class="v" points="69.92,169.97 60.91,186.51 70.86,186.51 79.87,169.97"/>';

  var CSS = '' +
    '.vo{position:fixed;inset:0;z-index:2147483600;overflow:hidden;background:#0B0E0A radial-gradient(70% 60% at 50% 44%,#1b2414,transparent 75%);color:#F2EFE6;font-family:Archivo,Sora,Rubik,system-ui,sans-serif;opacity:1;animation:vo-on .5s ease;transition:opacity .55s ease,transform .7s cubic-bezier(.6,0,.2,1)}@keyframes vo-on{from{opacity:0}}' +
    '.vo.off{opacity:0;transform:scale(1.03);pointer-events:none}' +
    '.vo *{box-sizing:border-box;margin:0}' +
    '.vo-snow{position:absolute;left:-40px;right:-40px;bottom:0;top:-600px;background:url(' + BASE + 'img/snow.png) 0 0/600px 600px;opacity:.75;animation:vo-fall 26s linear infinite}' +
    '.vo-snow.b{background-size:900px 900px;top:-900px;opacity:.5;animation:vo-fall2 21s linear infinite}' +
    '@keyframes vo-fall{to{transform:translate(-30px,600px)}}@keyframes vo-fall2{to{transform:translate(40px,900px)}}' +
    '.vo-b{position:absolute;top:0;width:var(--w);transform-origin:50% 0;transform:translateY(-120%);animation:vo-drop 1.5s cubic-bezier(.2,1.25,.35,1) var(--d) forwards}' +
    '.vo-b span{display:block;transform-origin:50% 0;animation:vo-sway var(--s) ease-in-out var(--d) infinite}' +
    '.vo-b i{display:block;width:1.4px;height:var(--y);margin:0 auto -3px;background:linear-gradient(#6d5a2c,#e6c57c)}' +
    '.vo-b img{display:block;width:100%;height:auto;max-width:none;border-radius:0}' +
    '@keyframes vo-drop{to{transform:none}}@keyframes vo-sway{0%,100%{transform:rotate(-2deg)}50%{transform:rotate(2deg)}}' +
    '.vo-mid{position:absolute;inset:0 0 14vh;display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center;padding:0 24px}' +
    '.vo-logo{width:clamp(150px,17vw,250px);height:auto;color:#F2EFE6;overflow:visible}' +
    '.vo-logo .v{fill:#A5C715;opacity:0;animation:vo-in .7s ease .25s forwards}' +
    '.vo-logo .l{fill:currentColor;opacity:0;animation:vo-in .8s ease .75s forwards}' +
    '@keyframes vo-in{from{opacity:0;transform:translateY(8px)}to{opacity:1;transform:none}}' +
    '.vo-say{position:relative;width:100%;height:clamp(120px,21vw,270px);margin-top:clamp(14px,2.4vw,34px)}' +
    '.vo-say p{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;font-weight:800;font-stretch:112%;line-height:.98;letter-spacing:-.028em;font-size:clamp(46px,10.4vw,150px);text-wrap:balance;text-align:center;text-transform:none;font-style:normal;font-family:inherit;color:inherit;max-width:none;width:auto;opacity:0}' +
    '.vo-say p.one{animation:vo-show 4.2s ease 1.5s both}.vo-say p.two{animation:vo-show 3s ease 5.5s both;color:#F0C15A}.vo-say p.three{font-size:clamp(34px,6.4vw,92px);animation:vo-stay .8s ease 8.3s both}' +
    '@keyframes vo-show{0%{opacity:0;transform:translateY(26px);filter:blur(10px)}16%,84%{opacity:1;transform:none;filter:none}100%{opacity:0;transform:translateY(-18px);filter:blur(8px)}}' +
    '@keyframes vo-stay{from{opacity:0;transform:translateY(20px)}to{opacity:1;transform:none}}' +
    '.vo-foot{position:absolute;left:0;right:0;bottom:max(6vh,30px);display:flex;justify-content:center;padding:0 24px}' +
    '.vo-go{position:relative;display:block;width:min(420px,100%);height:60px;border:1.5px solid rgba(242,239,230,.34);border-radius:99px;overflow:hidden;background:rgba(242,239,230,.07);color:#F2EFE6;font:700 18px/60px Archivo,Sora,Rubik,system-ui,sans-serif;text-align:center;text-decoration:none;cursor:pointer;padding:0;-webkit-tap-highlight-color:transparent}' +
    '.vo-go b,.vo-go u{position:absolute;inset:0;font:inherit;letter-spacing:0;text-transform:none;text-decoration:none;white-space:nowrap}.vo-go b{color:#F2EFE6}' +
    '.vo-go u{background:linear-gradient(90deg,#A5C715 0,#A5C715 42%,#F0C15A 62%,#D3262F 88%,#B3141F 100%);color:#10130C;clip-path:inset(0 100% 0 0);animation:vo-fill var(--t) linear forwards}' +
    '@keyframes vo-fill{to{clip-path:inset(0 0 0 0)}}' +
    '.vo-go:focus-visible,.vo-skip:focus-visible{outline:3px solid #A5C715;outline-offset:4px}' +
    '.vo-skip{position:absolute;top:max(18px,env(safe-area-inset-top));right:18px;min-width:76px;height:44px;border:0;border-radius:99px;background:rgba(242,239,230,.12);color:#F2EFE6;font:600 16px/44px Archivo,Sora,Rubik,system-ui,sans-serif;cursor:pointer;padding:0 20px}' +
    '@media (max-width:700px){.vo-b.r2,.vo-b.l2{display:none}}';

  function make(tag, cls, html) { var e = document.createElement(tag); if (cls) e.className = cls; if (html) e.innerHTML = html; return e; }

  function bauble(name, cls, css, w) {
    var b = make('div', 'vo-b ' + cls, '<span><i></i><img alt="" width="604" height="700"></span>');
    b.querySelector('img').src = BASE + 'img/' + name + '.webp';
    b.style.cssText = css + ';--w:' + w;
    return b;
  }

  function play(o) {
    o = o || {};
    var end = function () { if (o.onEnd) { var f = o.onEnd; o.onEnd = null; f(); } };
    if (matchMedia('(prefers-reduced-motion: reduce)').matches || document.querySelector('.vo')) { end(); return { stop: function () {} }; }
    var root = document.documentElement, was = root.style.overflow, back = document.activeElement;
    var box = make('div', 'vo'); box.setAttribute('role', 'dialog'); box.setAttribute('aria-modal', 'true'); box.setAttribute('aria-label', cy ? 'Nadolig Llawen' : 'Merry Christmas');
    box.style.setProperty('--t', LONG + 'ms');
    var st = make('style'); st.textContent = CSS; box.appendChild(st);
    var deco = make('div'); deco.setAttribute('aria-hidden', 'true');
    deco.appendChild(make('div', 'vo-snow')); deco.appendChild(make('div', 'vo-snow b'));
    deco.appendChild(bauble('lime', 'l1', 'left:3vw;--y:11vh;--d:.15s;--s:6.5s', 'clamp(84px,13vw,210px)'));
    deco.appendChild(bauble('black', 'l2', 'left:18vw;--y:4vh;--d:.4s;--s:5.4s', 'clamp(50px,6vw,100px)'));
    deco.appendChild(bauble('gold', 'r1', 'right:4vw;--y:16vh;--d:.3s;--s:7.4s', 'clamp(78px,12vw,200px)'));
    deco.appendChild(bauble('lime', 'r2', 'right:19vw;--y:3vh;--d:.55s;--s:5.8s', 'clamp(46px,5.4vw,90px)'));
    box.appendChild(deco);
    var one = cy ? 'Nadolig Llawen' : 'Merry Christmas', two = cy ? 'Merry Christmas' : 'Nadolig Llawen';
    var three = o.last || (cy ? 'gan bawb yn Vesopa' : 'from all of us at Vesopa');
    var mid = make('div', 'vo-mid', '<svg class="vo-logo" viewBox="42.5 153.4 255.2 33.2" role="img" aria-label="Vesopa"><g class="l">' + WORD + '</g>' + V + '</svg><div class="vo-say"><p class="one"></p><p class="two"></p><p class="three"></p></div>');
    var p = mid.querySelectorAll('p'); p[0].textContent = one; p[1].textContent = two; p[2].textContent = three; p[1].lang = cy ? 'en' : 'cy';
    box.appendChild(mid);
    var words = o.go || (cy ? 'Ymlaen i’r wefan' : 'Go to the site');
    var go = make(o.href ? 'a' : 'button', 'vo-go', '<b></b><u aria-hidden="true"></u>'); if (o.href) go.href = o.href; else go.type = 'button';
    go.querySelector('b').textContent = words; go.querySelector('u').textContent = words;
    var foot = make('div', 'vo-foot'); foot.appendChild(go); box.appendChild(foot);
    var skip = make('button', 'vo-skip'); skip.type = 'button'; skip.textContent = cy ? 'Hepgor' : 'Skip'; box.appendChild(skip);

    var over = false, timer;
    function stop(now) {
      if (over) return; over = true; clearTimeout(timer);
      document.removeEventListener('keydown', keys, true); root.style.overflow = was;
      end();
      if (now === true) { box.remove(); return; }
      box.classList.add('off'); setTimeout(function () { box.remove(); }, 750);
      if (back && back.focus && back !== document.body) try { back.focus({ preventScroll: true }); } catch (e) { /* gone */ }
    }
    function keys(e) {
      if (e.key === 'Escape') { e.preventDefault(); stop(); }
      if (e.key === 'Tab') { e.preventDefault(); (document.activeElement === go ? skip : go).focus(); }
      // A button of the page underneath may still hold the focus: a key is for the opening, not for it.
      if ((e.key === 'Enter' || e.key === ' ') && !box.contains(document.activeElement)) { e.preventDefault(); e.stopPropagation(); stop(); }
    }
    skip.addEventListener('click', stop); if (!o.href) go.addEventListener('click', stop);
    document.addEventListener('keydown', keys, true);
    root.style.overflow = 'hidden'; root.appendChild(box);
    timer = setTimeout(stop, LONG + 150);
    return { stop: stop };
  }

  window.VesopaOpening = { play: play, LONG: LONG };
}());
