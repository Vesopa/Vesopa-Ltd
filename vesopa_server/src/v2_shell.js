/**
 * The new back office's page (/v2/, 2026-12-09): the classic index.html with
 * `data-shell="v2"` on <html> (app.js then puts /v2 in front of every
 * address) and v2.css and v2.js added. Same pages, same scripts: nothing can
 * go missing. Used by server.js and by test/backoffice-v2-browser.test.js.
 */
/*
 * The opening: the Vesopa V forming from its three pieces, as on
 * vesopasoftware.com (logo.svg, all lime; owner, 2026-12-11), when the back office is opened after six
 * hours or more away (owner, 2026-12-11). Since the owner's 2026-12-11
 * "opening the back office after closing Chrome ... showing too much
 * redirects instead of showing a loading V formation animation again and
 * again until it finishes loading the skeleton": on every full load of /v2/.
 * Only when the back office starts, never on a reload or going back (owner,
 * 2026-12-11: "website starting every time should show the V animation ...
 * reloading ... shouldn't show the V, instead the skeleton").
 * The V forms, then breathes (its pieces part and re-form) until the sign-in
 * form is up or app.js has shown the page asked for, and lifts itself (its own
 * script, so the classic back office, which has no v2.js, gets it too).
 */
const SPLASH = `
    <style id="v2-splash-css">
      #v2-splash { position: fixed; inset: 0; z-index: 3000; pointer-events: none; display: grid; place-items: center; background: #0B0E0A; transition: opacity .45s ease, visibility 0s linear .45s; }
      #v2-splash.out { opacity: 0; visibility: hidden; }
      #v2-splash.day { background: #F2EFE6; }
      /* The real Vesopa V (logo.svg): two lime pieces and a near-black one; on a dark ground that one is white. */
      #v2-splash .p3 { fill: #FFFFFF; }
      #v2-splash.day .p3 { fill: #1D1D1B; }
      /* Formed the way the logo is drawn (owner, 2026-12-11: "V animation also needs work"): each piece slides
         into place along its own diagonal, solid and crisp, no spin, bounce, glow or shadow; then, while the page
         loads, the three part by a few pixels along their lines and close again, never fading or overlapping. */
      #v2-splash svg { width: 132px; height: auto; overflow: visible; shape-rendering: geometricPrecision; animation: v2sp-settle .7s cubic-bezier(.2,.8,.2,1) .95s both; }
      #v2-splash polygon { fill: #A5C715; opacity: 0; }
      #v2-splash .p1 { transform: translate(-9px, -16px); animation: v2sp-in .6s cubic-bezier(.2,.8,.2,1) .05s forwards; }
      #v2-splash .p2 { transform: translate(9px, -16px); animation: v2sp-in .6s cubic-bezier(.2,.8,.2,1) .25s forwards; }
      #v2-splash .p3 { transform: translate(4px, 14px); animation: v2sp-in .6s cubic-bezier(.2,.8,.2,1) .45s forwards; }
      /* Solid early, so a piece never shows through another while it slides. */
      @keyframes v2sp-in { 30% { opacity: 1; } to { opacity: 1; transform: none; } }
      @keyframes v2sp-settle { 0%, 100% { transform: none; } 50% { transform: scale(1.04); } }
      #v2-splash.wait svg { animation: none; }
      #v2-splash.wait polygon { opacity: 1; transform: none; animation: v2sp-a 1.6s cubic-bezier(.45,0,.55,1) infinite; }
      #v2-splash.wait .p2 { animation-name: v2sp-b; }
      #v2-splash.wait .p3 { animation-name: v2sp-c; }
      @keyframes v2sp-a { 0%, 100% { transform: none; } 50% { transform: translate(-1.6px, -3px); } }
      @keyframes v2sp-b { 0%, 100% { transform: none; } 50% { transform: translate(1.6px, -3px); } }
      @keyframes v2sp-c { 0%, 100% { transform: none; } 50% { transform: translate(1.6px, 3px); } }
      @media (prefers-reduced-motion: reduce) { #v2-splash * { animation-duration: .01s !important; animation-delay: 0s !important; } }
    </style>
    <script>(function(){try{var nv=performance.getEntriesByType&&performance.getEntriesByType('navigation')[0];if(nv&&(nv.type==='reload'||nv.type==='back_forward'))return;var n=Date.now();try{localStorage.setItem('vesopa.v2.lastOpen',String(n));}catch(e){}var s=document.createElement('div');s.id='v2-splash';s.setAttribute('aria-hidden','true');s.innerHTML='<svg viewBox="0 0 46.35 33.09"><polygon class="p1" points="9.95 0 0 0 18.01 33.09 27.96 33.09 9.95 0"/><polygon class="p2" points="27.4 16.54 37.35 16.54 46.35 0 36.4 0 27.4 16.54"/><polygon class="p3" points="27.4 16.54 18.39 33.09 28.34 33.09 37.35 16.54 27.4 16.54"/></svg>';if(!(function(){try{var t=localStorage.getItem('vesopa.theme');if(t==='dark')return true;if(t==='light')return false;}catch(e){}return !!(window.matchMedia&&matchMedia('(prefers-color-scheme: dark)').matches);})())s.className='day';document.documentElement.appendChild(s);window.__v2Splash=n;setTimeout(function(){if(s.parentNode&&!s.classList.contains('out'))s.classList.add('wait');},1250);var done=false,lift=function(){if(done)return;done=true;clearInterval(iv);setTimeout(function(){s.classList.add('out');setTimeout(function(){if(s.parentNode)s.parentNode.removeChild(s);},600);},Math.max(0,1000-(Date.now()-n)));},ready=function(){if(document.readyState==='loading')return false;var l=document.getElementById('login');if(l&&!l.hidden)return true;var a=document.getElementById('app');return !!(a&&!a.hidden&&document.documentElement.getAttribute('data-view-shown')==='1');},iv=setInterval(function(){if(ready())lift();},80);setTimeout(lift,12000);}catch(e){}})();</script>`;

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
    .replace('</head>', '    <link rel="stylesheet" href="/v2.css" />\n    <link rel="stylesheet" href="/v2-narrow.css" />\n</head>')
    .replace('<script src="/app.js"></script>', '<script src="/v2.js"></script>\n    <script src="/app.js"></script>');
}

module.exports = { toV2, SPLASH };
