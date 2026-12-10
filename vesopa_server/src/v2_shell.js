/**
 * The new back office's page (/v2/, 2026-12-09): the classic index.html with
 * `data-shell="v2"` on <html> (app.js then puts /v2 in front of every
 * address) and v2.css and v2.js added. Same pages, same scripts: nothing can
 * go missing. Used by server.js and by test/backoffice-v2-browser.test.js.
 */
/*
 * The opening: the Vesopa V forming from its three pieces, as on
 * vesopasoftware.com (logo.svg, all lime; owner, 2026-12-11), when the back office is opened after six
 * hours or more away (owner, 2026-12-11). Written into the page's head so it
 * is the first thing painted, before the app; v2.js lifts it once the page
 * is ready. Under six hours, nothing is shown and nothing waits.
 */
const SPLASH = `
    <style id="v2-splash-css">
      #v2-splash { position: fixed; inset: 0; z-index: 3000; pointer-events: none; display: grid; place-items: center; background: #0B0E0A; transition: opacity .45s ease, visibility 0s linear .45s; }
      #v2-splash.out { opacity: 0; visibility: hidden; }
      #v2-splash svg { width: 132px; height: auto; overflow: visible; animation: v2sp-settle .5s ease 1.2s both; }
      #v2-splash polygon { fill: #A5C715; stroke: #A5C715; stroke-width: .3; stroke-linejoin: round; opacity: 0; transform-box: fill-box; transform-origin: center; }
      #v2-splash .p1 { transform: translate(-26px, -34px) rotate(-8deg); animation: v2sp-in .55s cubic-bezier(.32,1.3,.5,1) .1s forwards; }
      #v2-splash .p2 { transform: translate(26px, -34px) rotate(8deg); animation: v2sp-in .55s cubic-bezier(.32,1.3,.5,1) .38s forwards; }
      #v2-splash .p3 { transform: translate(0, 36px) scale(.6); animation: v2sp-in .55s cubic-bezier(.32,1.3,.5,1) .66s forwards; }
      @keyframes v2sp-in { to { opacity: 1; transform: none; } }
      @keyframes v2sp-settle { 0% { transform: scale(1); } 45% { transform: scale(1.06); filter: drop-shadow(0 0 18px rgba(165,199,21,.45)); } 100% { transform: scale(1); filter: drop-shadow(0 0 0 rgba(165,199,21,0)); } }
      @media (prefers-reduced-motion: reduce) { #v2-splash * { animation-duration: .01s !important; animation-delay: 0s !important; } }
    </style>
    <script>(function(){try{var k='vesopa.v2.lastOpen',t=+localStorage.getItem(k)||0,n=Date.now();localStorage.setItem(k,String(n));if(n-t<216e5)return;var s=document.createElement('div');s.id='v2-splash';s.setAttribute('aria-hidden','true');s.innerHTML='<svg viewBox="0 0 46.35 33.09"><polygon class="p1" points="9.95 0 0 0 18.01 33.09 27.96 33.09 9.95 0"/><polygon class="p2" points="27.4 16.54 37.35 16.54 46.35 0 36.4 0 27.4 16.54"/><polygon class="p3" points="27.4 16.54 18.39 33.09 28.34 33.09 37.35 16.54 27.4 16.54"/></svg>';document.documentElement.appendChild(s);window.__v2Splash=n;}catch(e){}})();</script>`;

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
