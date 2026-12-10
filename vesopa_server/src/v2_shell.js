/**
 * The new back office's page (/v2/, 2026-12-09): the classic index.html with
 * `data-shell="v2"` on <html> (app.js then puts /v2 in front of every
 * address) and v2.css and v2.js added. Same pages, same scripts: nothing can
 * go missing. Used by server.js and by test/backoffice-v2-browser.test.js.
 */
/*
 * The opening: the Vesopa V forming, when the back office is opened after six
 * hours or more away (owner, 2026-12-11). Written into the page's head so it
 * is the first thing painted, before the app; v2.js lifts it once the page
 * is ready. Under six hours, nothing is shown and nothing waits.
 */
const SPLASH = `
    <style id="v2-splash-css">
      #v2-splash { position: fixed; inset: 0; z-index: 3000; pointer-events: none; display: grid; place-items: center; background: #0B0E0A; transition: opacity .45s ease, visibility 0s linear .45s; }
      #v2-splash.out { opacity: 0; visibility: hidden; }
      #v2-splash .sp { display: grid; justify-items: center; gap: 18px; }
      #v2-splash .tile { width: 96px; height: 96px; border-radius: 26px; background: #A5C715; display: grid; place-items: center; transform: scale(.6); opacity: 0; animation: v2sp-tile .55s cubic-bezier(.32,1.4,.5,1) .05s forwards; box-shadow: 0 18px 50px rgba(165,199,21,.25); }
      #v2-splash svg path { fill: none; stroke: #0B0E0A; stroke-width: 7; stroke-linecap: round; stroke-linejoin: round; stroke-dasharray: 40; stroke-dashoffset: 40; }
      #v2-splash .a { animation: v2sp-draw .38s cubic-bezier(.6,0,.4,1) .45s forwards; }
      #v2-splash .b { animation: v2sp-draw .38s cubic-bezier(.6,0,.4,1) .78s forwards; }
      #v2-splash .word { font: 700 22px/1 -apple-system, 'Segoe UI', Inter, Roboto, Arial, sans-serif; letter-spacing: .02em; color: #F2EFE6; opacity: 0; transform: translateY(8px); animation: v2sp-word .45s ease 1.05s forwards; }
      @keyframes v2sp-tile { to { transform: scale(1); opacity: 1; } }
      @keyframes v2sp-draw { to { stroke-dashoffset: 0; } }
      @keyframes v2sp-word { to { opacity: 1; transform: none; } }
      @media (prefers-reduced-motion: reduce) { #v2-splash * { animation-duration: .01s !important; animation-delay: 0s !important; } }
    </style>
    <script>(function(){try{var k='vesopa.v2.lastOpen',t=+localStorage.getItem(k)||0,n=Date.now();localStorage.setItem(k,String(n));if(n-t<216e5)return;var s=document.createElement('div');s.id='v2-splash';s.setAttribute('aria-hidden','true');s.innerHTML='<div class="sp"><div class="tile"><svg viewBox="0 0 48 48" width="62" height="62"><path class="a" d="M12 13l12 23"/><path class="b" d="M24 36l12-23"/></svg></div><div class="word">Vesopa</div></div>';document.documentElement.appendChild(s);window.__v2Splash=n;}catch(e){}})();</script>`;

function toV2(html) {
  return String(html)
    .replace('<html', '<html data-shell="v2"')
    .replace('<meta charset="utf-8" />', `<meta charset="utf-8" />${SPLASH}`)
    // Its own app manifest, so "Install app" installs /v2/ (2026-12-10).
    .replace('href="/manifest.webmanifest"', 'href="/manifest-v2.webmanifest"')
    // iPhone: the Home Screen icon and a full-screen app once added there
    // (2026-12-10: Add to Home Screen from Home, then notifications).
    .replace('<link rel="apple-touch-icon" href="/assets/favicon.png" />',
      '<link rel="apple-touch-icon" sizes="180x180" href="/assets/v2/icon-180.png" />\n'
      + '    <meta name="apple-mobile-web-app-capable" content="yes" />\n'
      + '    <meta name="mobile-web-app-capable" content="yes" />\n'
      + '    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent" />')
    .replace('</head>', '    <link rel="stylesheet" href="/v2.css" />\n</head>')
    .replace('<script src="/app.js"></script>', '<script src="/v2.js"></script>\n    <script src="/app.js"></script>');
}

module.exports = { toV2, SPLASH };
