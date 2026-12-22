/**
 * play.vesopa.com (Vesopa Play, 2026-12-19): where a venue's manager connects
 * Spotify and Apple Music, and the Apple Music web player.
 *
 * A till or Vesopa Go device shows a code (and QR) from POST /till/play/link;
 * the manager opens play.vesopa.com/connect?code=… on their own phone, so no
 * music password is typed into a shared till. The code names the venue for
 * 15 minutes and nothing else.
 *
 * Served on PLAY_HOST (default play.vesopa.com), and on every host under
 * /vesopa-play so it works before the domain points here. Later this host
 * becomes the 3D "Vesopa Shop" walk-through; these paths stay.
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

const DESCRIPTION = 'Vesopa Play connects a venue\'s Spotify or Apple Music to Vesopa EPOS and Vesopa Go: choose the music and the speaker from the till or a phone.';
const BRAND = path.join(__dirname, '..', 'public', 'play-assets', 'brand');

function shell(title, body, { script = '', head = '', canonical = null } = {}) {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title>
<meta name="description" content="${esc(DESCRIPTION)}">
${canonical ? `<link rel="canonical" href="https://${PLAY_HOST}${canonical}">` : '<meta name="robots" content="noindex">'}
<meta name="theme-color" content="#0B0E0A">
<meta name="application-name" content="Vesopa Play">
<meta name="apple-mobile-web-app-title" content="Vesopa Play">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Vesopa">
<meta property="og:title" content="Vesopa Play: the venue's music, from the till">
<meta property="og:description" content="${esc(DESCRIPTION)}">
<meta property="og:url" content="https://${PLAY_HOST}/">
<meta property="og:image" content="https://${PLAY_HOST}/play-assets/brand/og-play.png?v=2">
<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
<meta property="og:image:alt" content="Vesopa Play: the venue's music, from the till and Vesopa Go.">
<meta property="og:locale" content="en_GB">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="Vesopa Play: the venue's music, from the till">
<meta name="twitter:description" content="${esc(DESCRIPTION)}">
<meta name="twitter:image" content="https://${PLAY_HOST}/play-assets/brand/og-play.png?v=2">
<link rel="icon" href="/play-assets/brand/logo.svg" type="image/svg+xml">
<link rel="icon" href="/play-assets/brand/icon-32.png" sizes="32x32" type="image/png">
<link rel="alternate icon" href="/favicon.ico" sizes="48x48 32x32 16x16">
<link rel="apple-touch-icon" href="/play-assets/brand/apple-touch-icon.png">
<link rel="manifest" href="/play-assets/brand/play.webmanifest">
<link rel="preconnect" href="https://fonts.googleapis.com"><link href="https://fonts.googleapis.com/css2?family=Archivo:wght@400;600;800&display=swap" rel="stylesheet">
<style>
:root{--ink:#0B0E0A;--lime:#A5C715;--olive:#5E7A0E;--paper:#F2EFE6}
*{box-sizing:border-box}body{margin:0;font-family:Archivo,system-ui,sans-serif;background:var(--ink);color:var(--paper);min-height:100vh}
main{max-width:560px;margin:0 auto;padding:28px 20px 60px}
.brand{display:flex;align-items:center;gap:10px;font-weight:800;letter-spacing:.02em;margin-bottom:26px}
.brand{display:inline-flex;align-items:flex-end;gap:9px;text-decoration:none;color:var(--lime);font-size:22px;line-height:.85}.brand img{height:21px;display:block}
footer{max-width:560px;margin:0 auto;padding:0 20px 40px;color:#77756e;font-size:13px;line-height:1.6}footer a{color:#9c9a92}
h1{font-size:30px;line-height:1.1;margin:0 0 10px}p{line-height:1.5;color:#d9d6cc}
.card{background:#151a13;border:1px solid #273021;border-radius:16px;padding:18px;margin:14px 0}
.card h2{margin:0 0 6px;font-size:19px;display:flex;align-items:center;gap:10px}
.card h2 img{height:26px}
.btn{display:inline-flex;align-items:center;gap:8px;border:0;border-radius:999px;padding:12px 20px;font:600 16px Archivo,system-ui;cursor:pointer;text-decoration:none}
.btn.main{background:var(--lime);color:var(--ink)}.btn.ghost{background:transparent;color:var(--paper);border:1px solid #3a4532}
.btn.spotify{background:#000;color:#fff;border:1px solid #2a2a2a;padding:12px 22px}.btn.spotify img{height:28px}.btn.spotify span{font-weight:600}.btn.apple{background:#fff;color:#000}
.btn img{height:20px}
.ok{color:var(--lime)}.bad{color:#ff8a7a}.muted{color:#9c9a92;font-size:14px}
input{font:600 22px Archivo,system-ui;letter-spacing:.2em;text-transform:uppercase;padding:12px 14px;border-radius:12px;border:1px solid #3a4532;background:#0f130d;color:var(--paper);width:100%}
.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.list{list-style:none;padding:0;margin:8px 0}.list li{display:flex;gap:12px;align-items:center;padding:8px 0;border-bottom:1px solid #222a1d}
.list img.art{width:52px;height:52px;border-radius:6px}.list .t{flex:1;min-width:0}.list .t b{display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.list a{color:var(--lime);font-size:13px}
</style>${head}</head><body><main>
<a class="brand" href="/" aria-label="Vesopa Play home"><img src="/play-assets/brand/vesopa-wordmark-on-dark.svg" alt="Vesopa"><span>Play</span></a>
${body}
</main>
<footer>Vesopa Play is made by <a href="https://vesopasoftware.com/">Vesopa Software</a>. Spotify is a trademark of Spotify AB. Apple Music is a trademark of Apple Inc. Alexa and Echo are trademarks of Amazon.com, Inc. or its affiliates. None of them endorses Vesopa.
· <a href="https://vesopasoftware.com/privacy">Privacy</a> · <a href="https://vesopasoftware.com/terms">Terms</a></footer>
${script}</body></html>`;
}

function resultPage({ ok, title, text, back = null }) {
  return shell(title, `<h1 class="${ok ? 'ok' : 'bad'}">${esc(title)}</h1><p>${esc(text)}</p>
${back ? `<p><a class="btn ghost" href="${esc(back)}">Back</a></p>` : '<p class="muted">You can close this page.</p>'}
<script>(function(){try{if(window.opener&&window.opener.location.origin===location.origin){window.opener.postMessage({type:'vesopa:play',ok:${ok ? 'true' : 'false'}},location.origin);setTimeout(function(){window.close();},900);}}catch(e){}})()</script>`);
}

function landing(base) {
  return shell('Vesopa Play: the venue\'s music, from the till', `<h1>The venue's music, from the till.</h1>
<p>Vesopa Play connects your Spotify or Apple Music account to Vesopa EPOS and Vesopa Go, so the team can choose the music and the speaker from the till or a phone.</p>
<div class="card"><h2>Got a code from the till?</h2>
<p class="muted">On the till or in Vesopa Go, open Vesopa Play and press Connect. Type the code it shows.</p>
<form class="row" action="${base}/connect" method="get"><input name="code" maxlength="10" autocomplete="off" placeholder="ABCD2345" required>
<button class="btn main" type="submit">Continue</button></form></div>
<div class="card"><h2>Alexa</h2><p class="muted">Show orders and play the venue's music on an Amazon Echo.</p>
<a class="btn ghost" href="https://${PLAY_HOST}/alexa">Connect or manage Alexa</a></div>
<p class="muted">Spotify Premium or an Apple Music subscription is needed. Music is played under your own account.</p>`, { canonical: '/' });
}

function connectPage(base, code, venue, only = null) {
  return shell('Connect music · Vesopa Play', `<h1>Connect music${venue ? ` for ${esc(venue)}` : ''}</h1>
<p>Sign in with the account the venue plays from. You can connect both.</p>
<div class="card" id="sp-card"${only === 'apple' ? ' hidden' : ''}><h2><img src="/play-assets/spotify-logo-white.svg" alt="Spotify" onerror="this.replaceWith(document.createTextNode('Spotify'))"></h2>
<p id="sp-state" class="muted">Checking…</p>
<button class="btn spotify" id="sp-go" aria-label="Connect with Spotify"><span id="sp-go-text">Connect with</span><img src="/play-assets/spotify-logo-green.svg" alt="Spotify"></button></div>
<div class="card"><h2><img src="/play-assets/apple-music-icon.svg" alt="" style="height:30px;border-radius:7px">Apple Music</h2>
<p id="am-state" class="muted">Checking…</p>
<button class="btn apple" id="am-go">Connect with Apple Music</button>
<p class="muted">Apple Music plays on the device where you connect it. To play it on the till, open <a class="ok" href="${base}/player?code=${esc(code)}">the Vesopa Play player</a> on the till. On an iPhone or iPad, send it to speakers with AirPlay from Control Centre.</p><p class="muted">Apple Music is a trademark of Apple Inc. A subscription is needed.</p></div>
<p id="msg" class="muted"></p>`, {
    head: `<script src="${MUSICKIT_JS}" data-web-components async></script>`,
    script: `<script>
const CODE=${js(cleanCode(code))}, BASE=${js(base)};
const say=(t,bad)=>{const m=document.getElementById('msg');m.textContent=t||'';m.className=bad?'bad':'muted'};
async function j(path,opts){const r=await fetch(BASE+path,Object.assign({headers:{'Content-Type':'application/json'}},opts||{}));const b=await r.json().catch(()=>({}));if(!r.ok)throw new Error(b.error||('Error '+r.status));return b}
function show(s){
  const sp=s.spotify||{},am=s.apple||{};
  document.getElementById('sp-state').innerHTML=!s.configured.spotify?'Not set up yet.':sp.connected?'<span class="ok">Connected: '+(sp.account||'Spotify')+'</span>'+(sp.premium===false?' <span class="bad">(not Premium)</span>':''):'Not connected.';
  document.getElementById('am-state').innerHTML=!s.configured.apple?'Not set up yet.':am.connected?'<span class="ok">Connected</span>':'Not connected.';
  document.getElementById('sp-go-text').textContent=sp.connected?'Connect a different account on':'Connect with';
}
j('/connect/status?code='+encodeURIComponent(CODE)).then(show).catch(e=>say(e.message,true));
document.getElementById('sp-go').onclick=async()=>{try{const r=await j('/connect/spotify',{method:'POST',body:JSON.stringify({code:CODE})});location.href=r.url}catch(e){say(e.message,true)}};
document.getElementById('am-go').onclick=async()=>{
  try{
    const d=await j('/connect/apple-token?code='+encodeURIComponent(CODE));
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
  return shell('Player · Vesopa Play', `<h1 style="display:flex;align-items:center;gap:12px"><img src="/play-assets/apple-music-icon.svg" alt="" style="height:40px;border-radius:9px">Apple Music</h1>
<div class="card"><div class="row"><img id="np-art" class="art" style="width:72px;height:72px;border-radius:8px;display:none" alt="">
<div class="t" style="flex:1"><b id="np-title">Nothing playing</b><span id="np-artist" class="muted"></span></div></div>
<div class="row" style="margin-top:12px"><button class="btn ghost" id="prev">Back</button><button class="btn main" id="toggle">Play</button><button class="btn ghost" id="next">Next</button>
<input id="vol" type="range" min="0" max="100" value="80" style="flex:1;padding:0;height:6px"></div></div>
<div class="card"><div class="row"><input id="q" placeholder="Search Apple Music" style="letter-spacing:0;text-transform:none;font-size:17px"><button class="btn main" id="search">Search</button></div>
<ul class="list" id="results"></ul></div>
<p><a id="am-badge" href="https://music.apple.com/" target="_blank" rel="noopener"><img src="/play-assets/apple-music-badge.svg" alt="Listen on Apple Music" style="height:40px"></a></p>
<p class="muted">To play on other speakers: AirPlay from Control Centre on an iPhone, iPad or Mac, or the computer's own sound output on the till. Apple Music is a trademark of Apple Inc.</p>
<p id="msg" class="muted"></p>`, {
    head: `<script src="${MUSICKIT_JS}" data-web-components async></script>`,
    script: `<script>
const CODE=${js(cleanCode(code))}, BASE=${js(base)}; let mk=null;
const $=(id)=>document.getElementById(id); const say=(t,bad)=>{$('msg').textContent=t||'';$('msg').className=bad?'bad':'muted'};
async function j(path){const r=await fetch(BASE+path);const b=await r.json().catch(()=>({}));if(!r.ok)throw new Error(b.error||('Error '+r.status));return b}
async function start(){
  if(!window.MusicKit){setTimeout(start,300);return}
  try{const d=await j('/connect/apple-token?code='+encodeURIComponent(CODE));
    mk=await MusicKit.configure({developerToken:d.token,app:{name:d.app_name,build:d.build}});
    if(!mk.isAuthorized)await mk.authorize();
    mk.addEventListener('nowPlayingItemDidChange',np);mk.addEventListener('playbackStateDidChange',np);np();
  }catch(e){say(e.message,true)}
}
function np(){const it=mk&&mk.nowPlayingItem;$('np-title').textContent=it?it.title:'Nothing playing';$('np-artist').textContent=it?it.artistName:'';
  const a=it&&it.artwork?MusicKit.formatArtworkURL(it.artwork,144,144):'';$('np-art').style.display=a?'block':'none';if(a)$('np-art').src=a;
  $('toggle').textContent=mk&&mk.isPlaying?'Pause':'Play';
  const u=it&&it.attributes&&it.attributes.url;$('am-badge').href=u||'https://music.apple.com/'}
$('toggle').onclick=()=>mk&&(mk.isPlaying?mk.pause():mk.play());$('next').onclick=()=>mk&&mk.skipToNextItem();$('prev').onclick=()=>mk&&mk.skipToPreviousItem();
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

function siteRoutes({ svc }) {
  const router = express.Router();
  const json = express.json({ limit: '16kb' });
  const mount = (base) => {
    const r = express.Router();
    const fail = (res, e) => res.status(e.status && e.status < 600 ? e.status : 500).json({ error: e.message || 'Something went wrong.' });
    r.get('/', (req, res) => res.type('html').set('Cache-Control', 'public, max-age=300').send(landing(base)));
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
    r.get('/robots.txt', (req, res) => res.type('text/plain').send('User-agent: *\nAllow: /$\nDisallow: /connect\nDisallow: /alexa/\nDisallow: /player\n'));
    r.get('/player', (req, res) => res.type('html').set('Cache-Control', 'no-store').send(playerPage(base, cleanCode(req.query.code))));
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

module.exports = { siteRoutes, resultPage, PLAY_HOST, shell, hostOf, esc };
