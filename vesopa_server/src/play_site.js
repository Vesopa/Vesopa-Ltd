/**
 * play.vesopa.com (Vesopa Play, 2026-12-19): where a venue's manager connects
 * Spotify and Apple Music, and the Apple Music web player.
 *
 * A till or Vesopa Go device shows a code (and QR) from POST /till/play/link;
 * the manager opens play.vesopa.com/connect?code=… on their own phone, so no
 * music password is typed into a shared till. The code names the venue for
 * 15 minutes and nothing else.
 *
 * Or they sign in with Vesopa and choose the venue (play_connect.js), which
 * makes the same code for them.
 *
 * Served on PLAY_HOST (default play.vesopa.com), and on every host under
 * /vesopa-play so it works before the domain points here. Later this host
 * becomes the 3D "Vesopa Shop" walk-through; these paths stay. The home page is
 * play_home.js, the instructions (/guide) play_guide.js; every page in Welsh, under /cy/, is play_welsh.js.
 *
 * Brand: the website palette (#0B0E0A, #A5C715, #5E7A0E, #F2EFE6) and Archivo.
 * Spotify and Apple Music marks are their owners' official files in
 * public/play-assets/ (see its README), used as their guidelines say.
 */
'use strict';

const path = require('path');
const express = require('express');

const PLAY_HOST = String(process.env.PLAY_HOST || 'play.vesopa.com').trim().toLowerCase();
const hostOf = (req) => String(req.headers['x-forwarded-host'] || req.headers.host || '').split(',')[0].trim().toLowerCase().replace(/:\d+$/, '');
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const MUSICKIT_JS = 'https://js-cdn.music.apple.com/musickit/v3/musickit.js';
// A value put inside an inline <script>: JSON, with <, >, & and the line
// separators escaped, so nothing in it can close the script (CodeQL).
const js = (v) => JSON.stringify(v).replace(/[<>&\u2028\u2029]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
const cleanCode = (c) => String(c || '').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 16);

const DESCRIPTION = 'Play your own Spotify or Apple Music from the till, and show orders and bills on an Echo Show, a Google TV or a Chromecast.';
const BRAND = path.join(__dirname, '..', 'public', 'play-assets', 'brand');
// Pictures for a shared link, 1200 x 630 (tools/make_play_og.py). Each has a
// Welsh one beside it, <name>-cy.jpg, which play_welsh.js puts in.
const ART = {
  home: { url: `https://${PLAY_HOST}/play-assets/home/og.jpg?v=3`, alt: "A café counter with a small screen showing a customer's bill." },
  alexa: { url: `https://${PLAY_HOST}/play-assets/home/og-alexa.jpg?v=3`, alt: 'A small round speaker on a slate shelf beside a café kitchen.' },
};
/** The logo, drawing itself once (tools/make_play_logo.py). Above a heading, on the pages after the first. */
const MARK = '<img class="sign" src="/play-assets/brand/logo-animated.svg?v=3" width="92" height="92" alt="">';

/** What a page is, for search engines (schema.org). Only what the page itself says. */
function facts({ title, description, canonical, art }) {
  const site = `https://${PLAY_HOST}`;
  const maker = { '@id': 'https://vesopasoftware.com/#organization' };
  return {
    '@context': 'https://schema.org',
    '@graph': [
      { '@type': 'Organization', ...maker, name: 'Vesopa Software Ltd', url: 'https://vesopasoftware.com/' },
      { '@type': 'WebSite', '@id': `${site}/#website`, url: `${site}/`, name: 'Vesopa Play', inLanguage: ['en-GB', 'cy'], publisher: maker },
      {
        '@type': 'SoftwareApplication', '@id': `${site}/#app`, name: 'Vesopa Play', url: `${site}/`, applicationCategory: 'BusinessApplication', operatingSystem: 'Android, iOS, Windows',
        description: DESCRIPTION, image: `${site}/play-assets/brand/icon-512.png?v=3`, featureList: ['Your own music, from the till', 'Customer Display', 'Kitchen Display', 'Ask Alexa for a screen'], publisher: maker,
      },
      {
        '@type': 'WebPage', '@id': `${site}${canonical}#page`, url: `${site}${canonical}`, name: title, description, inLanguage: 'en-GB', isPartOf: { '@id': `${site}/#website` }, about: { '@id': `${site}/#app` },
        primaryImageOfPage: { '@type': 'ImageObject', url: art.url, width: 1200, height: 630 },
      },
    ],
  };
}
const FONT = 'https://fonts.googleapis.com/css2?family=Archivo:wdth,wght@100..125,400..800&display=swap';

/**
 * Every page of this host. `wide` pages (the home page) lay themselves out;
 * the others sit in one column. The page is written in English; play_welsh.js
 * turns the finished page into Welsh and adds English | Cymraeg to the header.
 */
function shell(title, body, { script = '', head = '', canonical = null, wide = false, nav = '', cta = '', description = DESCRIPTION, art = ART.home } = {}) {
  const page = `https://${PLAY_HOST}${canonical || '/'}`;
  return `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(description)}">
${canonical ? `<link rel="canonical" href="${page}">\n<meta name="robots" content="index,follow,max-image-preview:large">` : '<meta name="robots" content="noindex">'}
<meta name="theme-color" content="#0B0E0A">
<meta name="application-name" content="Vesopa Play">
<meta name="apple-mobile-web-app-title" content="Vesopa Play">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Vesopa Play">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:url" content="${page}">
<meta property="og:image" content="${art.url}">
<meta property="og:image:type" content="image/jpeg"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
<meta property="og:image:alt" content="${esc(art.alt)}">
<meta property="og:locale" content="en_GB"><meta property="og:locale:alternate" content="cy_GB">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${esc(title)}">
<meta name="twitter:description" content="${esc(description)}">
<meta name="twitter:image" content="${art.url}"><meta name="twitter:image:alt" content="${esc(art.alt)}">
<link rel="icon" href="/favicon.ico?v=3" sizes="48x48">
<link rel="icon" href="/play-assets/brand/logo-small.svg?v=3" type="image/svg+xml" sizes="any">
<link rel="apple-touch-icon" href="/play-assets/brand/apple-touch-icon.png?v=3">
<link rel="manifest" href="/play-assets/brand/play.webmanifest?v=3">
${canonical ? `<script type="application/ld+json">${js(facts({ title, description, canonical, art }))}</script>\n` : ''}<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin><link href="${FONT}" rel="stylesheet">
<style>
:root{--ink:#0B0E0A;--lime:#A5C715;--olive:#5E7A0E;--paper:#F2EFE6;--slate:#2A312B;--side:max(20px,${wide ? '5vw,calc((100vw - 1240px)/2)' : 'calc((100vw - 560px)/2)'})}
*{box-sizing:border-box}html{-webkit-text-size-adjust:100%}
body{margin:0;font-family:Archivo,system-ui,sans-serif;background:var(--ink);color:var(--paper);min-height:100vh;overflow-wrap:break-word}
:focus-visible{outline:3px solid var(--paper);outline-offset:3px;border-radius:6px}
.site{display:flex;align-items:center;gap:8px 28px;padding:18px var(--side);min-height:76px}
.brand{display:inline-flex;align-items:flex-end;gap:9px;margin-right:auto;text-decoration:none;color:var(--lime);font-weight:800;letter-spacing:.02em;font-size:22px;line-height:.85;padding:11px 0}.brand img{height:21px;width:auto;display:block}
.site nav{display:flex;align-items:center;gap:6px 26px}.site nav a{color:var(--paper);text-decoration:none;font-weight:600;font-size:16px;padding:10px 0;min-height:44px;display:inline-flex;align-items:center}.site nav a:hover{text-decoration:underline;text-underline-offset:5px;text-decoration-thickness:2px}.site nav .how{white-space:nowrap}
@media(max-width:400px){.site{gap:8px 14px}.site nav{gap:6px 14px}.site nav a{font-size:15px}}
@media(max-width:480px){.site .lang-switch .ls-full{display:none}.site .lang-switch .ls-short{display:inline}}
main{max-width:600px;margin:0 auto;padding:12px 20px 60px}main.wide{max-width:none;padding:0}
footer .who{margin:0 0 10px;color:#d9d6cc}footer{max-width:600px;margin:0 auto;padding:0 20px 40px;color:#a5a298;font-size:14px;line-height:1.6}footer.wide{max-width:none;padding:36px var(--side) 44px}footer a{color:#d9d6cc}
h1{font-size:32px;line-height:1.08;font-weight:800;font-stretch:110%;letter-spacing:-.015em;text-wrap:balance;margin:0 0 10px}p{line-height:1.5;color:#d9d6cc}
.card{background:#151a13;border:1px solid #273021;border-radius:16px;padding:18px;margin:14px 0}
.card h2{margin:0 0 6px;font-size:19px;display:flex;align-items:center;gap:10px}
.card h2 img{height:26px}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:8px;min-height:48px;border:0;border-radius:999px;padding:12px 22px;font:600 16px Archivo,system-ui,sans-serif;cursor:pointer;text-decoration:none}.btn:focus-visible{border-radius:999px}
.btn.main{background:var(--lime);color:var(--ink)}.btn.ghost{background:transparent;color:var(--paper);border:1px solid #6d7a63}
.btn.spotify{background:#000;color:#fff;border:1px solid #2a2a2a;padding:12px 22px}.btn.spotify img{height:28px}.btn.spotify span{font-weight:600}.btn.apple{background:#fff;color:#000}
.btn img{height:20px}
.ok{color:var(--lime)}.bad{color:#ff8a7a}.muted{color:#a5a298;font-size:15px}
input{font:600 22px Archivo,system-ui,sans-serif;letter-spacing:.2em;text-transform:uppercase;padding:12px 14px;border-radius:12px;border:1px solid #6d7a63;background:#0f130d;color:var(--paper);width:100%}
[type=range]{accent-color:var(--lime)}.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.list{list-style:none;padding:0;margin:8px 0}.list li{display:flex;gap:12px;align-items:center;padding:8px 0;border-bottom:1px solid #222a1d}
.list img.art{width:52px;height:52px;border-radius:6px}.list .t{flex:1;min-width:0}.list .t b{display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.list a{color:var(--lime);font-size:14px}
.venues{list-style:none;padding:0;margin:20px 0;display:grid;gap:10px}.venues form{margin:0}.venues button{width:100%;min-height:64px;display:flex;align-items:center;justify-content:space-between;gap:16px;text-align:left;font:600 19px/1.25 Archivo,system-ui,sans-serif;color:var(--paper);background:#151a13;border:1px solid #3a4532;border-radius:14px;padding:14px 20px;cursor:pointer;overflow-wrap:anywhere}
.venues button:hover{border-color:var(--lime);background:#1b2117}.venues button::after{content:"";flex:none;width:10px;height:10px;border:solid var(--lime);border-width:3px 3px 0 0;transform:rotate(45deg)}
.find{letter-spacing:0;text-transform:none;font-size:17px;margin-top:8px}
.sign{display:block;margin:4px 0 18px -6px}
.end{display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;margin-top:28px;padding-top:18px;border-top:1px solid #273021}.end form{margin:0}
@media(prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important;transition:none!important;scroll-behavior:auto!important}}
</style>${head}</head><body>
<header class="site"><a class="brand" href="/" aria-label="Vesopa Play home"><img src="/play-assets/brand/vesopa-wordmark-on-dark.svg" alt="Vesopa"><span data-no-tr>Play</span></a><nav aria-label="Vesopa Play">${nav}<a class="how" href="/guide">How to use</a><!--lang-->${cta}</nav></header>
<main${wide ? ' class="wide"' : ''}>
${body}
</main>
<footer${wide ? ' class="wide"' : ''}><p class="who">Vesopa Software Ltd, company number 17362206. Baglan Innovation Centre, Central Avenue, Baglan, Port Talbot, SA12 7AX. <a href="mailto:info@vesopa.com">info@vesopa.com</a></p>Vesopa Play is made by <a href="https://vesopasoftware.com/">Vesopa Software</a>. Spotify is a trademark of Spotify AB. Apple Music is a trademark of Apple Inc. Alexa and Echo are trademarks of Amazon.com, Inc. or its affiliates. Google TV and Chromecast are trademarks of Google LLC. The contactless symbol is a trademark of EMVCo, LLC. None of them endorses Vesopa.<br><a href="https://go.vesopa.com/">Vesopa Go</a> · <a href="https://vesopaepos.com/">Vesopa EPOS</a> · <a href="/guide">How to use Vesopa Play</a> · <a href="/alexa">Alexa</a> · <a href="https://vesopasoftware.com/privacy">Privacy</a> · <a href="https://vesopasoftware.com/terms">Terms</a></footer>
${script}</body></html>`;
}

function resultPage({ ok, title, text, back = null }) {
  return shell(title, `${MARK}<h1 class="${ok ? 'ok' : 'bad'}">${esc(title)}</h1><p>${esc(text)}</p>
${back ? `<p><a class="btn ghost" href="${esc(back)}">Back</a></p>` : '<p class="muted">You can close this page.</p>'}
<script>(function(){try{if(window.opener&&window.opener.location.origin===location.origin){window.opener.postMessage({type:'vesopa:play',ok:${ok ? 'true' : 'false'}},location.origin);setTimeout(function(){window.close();},900);}}catch(e){}})()</script>`);
}

function connectPage(base, code, venue, only = null) {
  return shell('Connect music · Vesopa Play', `${MARK}<h1>Connect music${venue ? ` for ${esc(venue)}` : ''}</h1>
<p>Use the account the venue plays from. You can connect both. You sign in on Spotify's or Apple's own page: Vesopa never asks for your music password.</p>
<div class="card" id="sp-card"${only === 'apple' ? ' hidden' : ''}><h2><img src="/play-assets/spotify-logo-white.svg" alt="Spotify" onerror="this.replaceWith(document.createTextNode('Spotify'))" data-no-tr></h2>
<p id="sp-state" class="muted">Checking…</p>
<button class="btn spotify" id="sp-go" aria-label="Connect with Spotify"><span id="sp-go-text">Connect with</span><img src="/play-assets/spotify-logo-green.svg" alt="Spotify"></button></div>
<div class="card"><h2><img src="/play-assets/apple-music-icon.svg" alt="" style="height:30px;border-radius:7px">Apple Music</h2>
<p id="am-state" class="muted">Checking…</p>
<button class="btn apple" id="am-go">Connect with Apple Music</button>
<p class="muted">Apple Music plays on the device where you connect it. To play it on the till, open <a class="ok" href="${base}/player?code=${esc(code)}">the Vesopa Play player</a> on the till. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.</p><p class="muted">Apple Music is a trademark of Apple Inc. A subscription is needed.</p></div>
<p id="msg" class="muted"></p>
<p><a class="ok" href="/guide#sign-in">What happens on Spotify's or Apple's page</a></p>`, {
    script: `<script>
const CODE=${js(cleanCode(code))}, BASE=${js(base)};
const say=(t,bad)=>{const m=document.getElementById('msg');m.textContent=t||'';m.className=bad?'bad':'muted'};
async function j(path,opts){const r=await fetch(BASE+path,Object.assign({headers:{'Content-Type':'application/json'}},opts||{}));const b=await r.json().catch(()=>({}));if(!r.ok)throw new Error(b.error||('Error '+r.status));return b}
function show(s){
  const sp=s.spotify||{},am=s.apple||{};
  const state=(id,ready,on,text,warn)=>{const e=document.getElementById(id);e.textContent=!ready?'Not set up yet.':on?text:'Not connected.';e.className=ready&&on?(warn?'bad':'ok'):'muted'};
  state('sp-state',s.configured.spotify,sp.connected,'Connected: '+(sp.account||'Spotify')+(sp.premium===false?' (not Premium)':''),sp.premium===false);
  if(sp.refused){const e=document.getElementById('sp-state');e.textContent=sp.last_error;e.className='bad'}
  state('am-state',s.configured.apple,am.connected,'Connected');
  document.getElementById('sp-go-text').textContent=sp.connected||sp.refused?'Connect a different account on':'Connect with';
  if(s.configured.apple&&!am.connected)apple().catch(()=>{});
}
// Apple's MusicKit is a whole music player, so it is fetched only while Apple
// Music is still to be connected, or when its button is touched, and is set up
// only by the press. It has to be here before the press: a browser lets Apple's
// sign-in window open only straight after one.
let kit=null;
function apple(){return kit||(kit=Promise.all([j('/connect/apple-token?code='+encodeURIComponent(CODE)),new Promise((yes,no)=>{
  const t=document.createElement('script');t.src=${js(MUSICKIT_JS)};t.async=true;t.onload=yes;t.onerror=()=>no(new Error('Apple Music is still loading. Try again in a moment.'));document.head.appendChild(t)})]).then(r=>r[0]).catch(e=>{kit=null;throw e}))}
j('/connect/status?code='+encodeURIComponent(CODE)).then(show).catch(e=>say(e.message,true));
document.getElementById('sp-go').onclick=async()=>{try{const r=await j('/connect/spotify',{method:'POST',body:JSON.stringify({code:CODE})});location.href=r.url}catch(e){say(e.message,true)}};
for(const n of ['pointerdown','focus'])document.getElementById('am-go').addEventListener(n,()=>apple().catch(()=>{}));
document.getElementById('am-go').onclick=async()=>{
  try{
    const d=await apple();
    if(!window.MusicKit){say('Apple Music is still loading. Try again in a moment.');return}
    const mk=await MusicKit.configure({developerToken:d.token,app:{name:d.app_name,build:d.build}});
    const userToken=await mk.authorize();
    show(await j('/connect/apple',{method:'POST',body:JSON.stringify({code:CODE,music_user_token:userToken})}));
    say('Apple Music connected.');
  }catch(e){say(e.message||'Apple Music sign-in was cancelled.',true)}
};
</script>`,
  });
}

// The Apple Music player: MusicKit JS plays here, in this browser (Apple Music
// has no Spotify Connect). Open it on the till, or on any device by the speakers.
function playerPage(base, code) {
  return shell('Player · Vesopa Play', `<h1>Vesopa Play player</h1>
<p class="muted" style="display:flex;align-items:center;gap:9px"><img src="/play-assets/apple-music-icon.svg" alt="" style="height:22px;border-radius:5px">Plays from the venue's own Apple Music. You sign in on Apple's page.</p>
<div class="card"><div class="row"><img id="np-art" class="art" style="width:72px;height:72px;border-radius:8px;display:none" alt="">
<div class="t" style="flex:1"><b id="np-title">Nothing playing</b><span id="np-artist" class="muted"></span></div></div>
<div class="row" style="margin-top:12px"><button class="btn ghost" id="prev">Back</button><button class="btn main" id="toggle">Play</button><button class="btn ghost" id="next">Next</button>
<input id="vol" type="range" min="0" max="100" value="80" style="flex:1;padding:0;height:6px"></div></div>
<div class="card"><div class="row"><input id="q" placeholder="Search Apple Music" style="letter-spacing:0;text-transform:none;font-size:17px"><button class="btn main" id="search">Search</button></div>
<ul class="list" id="results"></ul></div>
<p><a id="am-badge" href="https://music.apple.com/" target="_blank" rel="noopener"><img src="/play-assets/apple-music-badge.svg" alt="Listen on Apple Music" style="height:40px"></a></p>
<p class="muted">To play on other speakers: AirPlay from Control Centre on an iPhone, iPad or Mac, or the computer's own sound output on the till. Apple Music is a trademark of Apple Inc.</p>
<p id="msg" class="muted"></p>
<p><a class="ok" href="/guide#speaker">How to choose a speaker</a></p>`, {
    head: `<script src="${MUSICKIT_JS}" async></script>`,
    script: `<script>
const CODE=${js(cleanCode(code))}, BASE=${js(base)}; let mk=null;
const $=(id)=>document.getElementById(id); const say=(t,bad)=>{$('msg').textContent=t||'';$('msg').className=bad?'bad':'muted'};
async function j(path){const r=await fetch(BASE+path);const b=await r.json().catch(()=>({}));if(!r.ok)throw new Error(b.error||('Error '+r.status));return b}
async function start(){
  if(!window.MusicKit){setTimeout(start,300);return}
  try{const d=await j('/connect/apple-token?code='+encodeURIComponent(CODE));
    mk=await MusicKit.configure({developerToken:d.token,app:{name:d.app_name,build:d.build}});
    mk.addEventListener('nowPlayingItemDidChange',np);mk.addEventListener('playbackStateDidChange',np);
    if(!mk.isAuthorized)await mk.authorize();
    np();
  }catch(e){say(e.message,true)}
}
function np(){const it=mk&&mk.nowPlayingItem;$('np-title').textContent=it?it.title:'Nothing playing';$('np-artist').textContent=it?it.artistName:'';
  const a=it&&it.artwork?MusicKit.formatArtworkURL(it.artwork,144,144):'';$('np-art').style.display=a?'block':'none';if(a)$('np-art').src=a;
  $('toggle').textContent=mk&&mk.isPlaying?'Pause':'Play';
  const u=it&&it.attributes&&it.attributes.url;$('am-badge').href=u||'https://music.apple.com/'}
// A browser may stop the sign-in window that opened by itself: then this press opens it.
$('toggle').onclick=async()=>{if(!mk)return;try{if(!mk.isAuthorized){await mk.authorize();say('');np()}else if(mk.isPlaying)mk.pause();else await mk.play()}catch(e){say(e.message,true)}};
$('next').onclick=()=>mk&&mk.skipToNextItem();$('prev').onclick=()=>mk&&mk.skipToPreviousItem();
$('vol').oninput=(e)=>{if(mk)mk.volume=Number(e.target.value)/100};
$('search').onclick=async()=>{if(!mk)return;try{const sf=mk.storefrontId||'gb';
  const r=await mk.api.music('/v1/catalog/'+sf+'/search',{term:$('q').value,types:'songs,playlists,albums',limit:10});
  const res=r.data.results||{};const items=[].concat((res.songs||{}).data||[],(res.playlists||{}).data||[],(res.albums||{}).data||[]);
  $('results').innerHTML='';for(const x of items){const li=document.createElement('li');const at=x.attributes||{};
    const art=at.artwork?MusicKit.formatArtworkURL(at.artwork,104,104):'';
    li.innerHTML=(art?'<img class="art" alt="">':'')+'<div class="t"><b></b><span class="muted"></span>'+(at.url?'<br><a target="_blank" rel="noopener">Listen on Apple Music</a>':'')+'</div><button class="btn main">Play</button>';
    if(at.url)li.querySelector('a').href=at.url;
    if(art)li.querySelector('img').src=art;li.querySelector('b').textContent=at.name||'';li.querySelector('span').textContent=(at.artistName||at.curatorName||'')+' · '+x.type.replace(/s$/,'');
    li.querySelector('button').onclick=async()=>{const k=x.type==='songs'?'song':x.type==='albums'?'album':'playlist';await mk.setQueue({[k]:x.id,startPlaying:true})};
    $('results').appendChild(li)}}catch(e){say(e.message,true)}};
start();
</script>`,
  });
}

/** The pages a search engine may list, in both languages. */
const CHANGED = '2026-12-23'; // the public pages' words or pictures last changed
function sitemap() {
  const site = `https://${PLAY_HOST}`;
  const urls = [['/', ART.home], ['/guide', ART.home], ['/alexa', ART.alexa]].flatMap(([en, art]) => {
    const cy = en === '/' ? '/cy/' : `/cy${en}`;
    const both = [['en-GB', en], ['cy', cy], ['x-default', en]].map(([l, h]) => `<xhtml:link rel="alternate" hreflang="${l}" href="${site}${h}"/>`).join('');
    return [[en, art.url], [cy, art.url.replace('.jpg', '-cy.jpg')]].map(([u, image]) => `<url><loc>${site}${u}</loc><lastmod>${CHANGED}</lastmod>${both}<image:image><image:loc>${image}</image:loc></image:image></url>`);
  });
  return `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml" xmlns:image="http://www.google.com/schemas/sitemap-image/1.1">\n${urls.join('\n')}\n</urlset>\n`;
}

/** `canSignIn`: Connect with Vesopa is set up (play_connect.js). */
function siteRoutes({ svc, canSignIn = false }) {
  const router = express.Router();
  const json = express.json({ limit: '16kb' });
  const mount = (base) => {
    const r = express.Router();
    const fail = (res, e) => res.status(e.status && e.status < 600 ? e.status : 500).json({ error: e.message || 'Something went wrong.' });
    r.get('/', (req, res) => res.type('html').set('Cache-Control', 'private, max-age=300').send(homePage(base, { canSignIn })));
    r.get('/guide', (req, res) => res.type('html').set('Cache-Control', 'private, max-age=300').send(guidePage(base, { canSignIn })));
    r.get('/connect', async (req, res) => {
      const code = cleanCode(req.query.code);
      if (!code) return res.redirect(base || '/');
      try {
        const office = await svc.officeForLink(code);
        // ?apple=1 from a till's "Connect with Apple Music": that button alone.
        res.type('html').set('Cache-Control', 'no-store').send(connectPage(base, code, await svc.venueName(office), req.query.apple === '1' ? 'apple' : null));
      } catch (e) {
        res.status(400).type('html').send(resultPage({ ok: false, title: 'That code did not work', text: e.message, back: base || '/' }));
      }
    });
    r.get('/favicon.ico', (req, res) => res.set('Cache-Control', 'public, max-age=86400').sendFile(path.join(BRAND, 'favicon.ico')));
    r.get('/robots.txt', (req, res) => res.type('text/plain').send(`User-agent: *\nAllow: /$\nDisallow: /alexa/\nSitemap: https://${PLAY_HOST}/sitemap.xml\n`));
    r.get('/sitemap.xml', (req, res) => res.type('application/xml').send(sitemap()));
    // Only with a venue's code: an open page with Apple's name on it, on an address that
    // is not Apple's, is what a safe-browsing check looks for (2026-12-25).
    r.get('/player', async (req, res) => {
      const code = cleanCode(req.query.code);
      if (!code) return res.redirect(base || '/');
      try {
        await svc.officeForLink(code);
        res.type('html').set('Cache-Control', 'no-store').send(playerPage(base, code));
      } catch (e) {
        res.status(400).type('html').send(resultPage({ ok: false, title: 'That code did not work', text: e.message, back: base || '/' }));
      }
    });
    r.get('/connect/status', async (req, res) => {
      try { res.json(await svc.status(await svc.officeForLink(req.query.code))); } catch (e) { fail(res, e); }
    });
    r.post('/connect/spotify', json, async (req, res) => {
      try {
        const office = await svc.officeForLink(req.body && req.body.code);
        res.json({ url: await svc.beginSpotify(office, 'play.vesopa.com', { via: 'play' }) });
      } catch (e) { fail(res, e); }
    });
    r.get('/connect/apple-token', async (req, res) => {
      try { await svc.officeForLink(req.query.code); res.json(svc.appleDeveloperToken()); } catch (e) { fail(res, e); }
    });
    r.post('/connect/apple', json, async (req, res) => {
      try {
        const office = await svc.officeForLink(req.body && req.body.code);
        res.json(await svc.saveApple(office, req.body && req.body.music_user_token, 'play.vesopa.com'));
      } catch (e) { fail(res, e); }
    });
    return r;
  };
  const onHost = mount('');
  router.use((req, res, next) => (hostOf(req) === PLAY_HOST ? onHost(req, res, next) : next()));
  router.use('/vesopa-play', mount('/vesopa-play'));
  return router;
}

module.exports = { siteRoutes, resultPage, PLAY_HOST, shell, hostOf, esc, ART, MARK, js };
// They need shell(), above.
const { homePage } = require('./play_home');
const { guidePage } = require('./play_guide');
