/**
 * The home page of play.vesopa.com (owner, 2026-12-22: "proper images ...
 * proper Welsh ... the button Connect with Vesopa along with the code").
 *
 * The photographs are AI-generated rooms with our REAL screens put into them:
 * the Echo's own screen files (play_alexa_screens.js) and the TV page
 * (vesopa_go/web/site/app/cast/google). public/play-assets/README.md says how.
 * The three buttons under the first picture change what its screen shows, as
 * tapping a device does in Vesopa Go; they are radio buttons and CSS.
 *
 * Each picture is the first frame of a short film (tools/play_films/make.py)
 * that lies over it and plays only while it is seen: public/play-assets/films.js.
 * The Vesopa Reader's is its own 3D design on such a photograph (tools/play_films/reader);
 * "Turn it in 3D" puts the design itself in its place: public/play-assets/reader.js.
 */
'use strict';

const { shell, PLAY_HOST } = require('./play_site');

const IMG = '/play-assets/home';
const V = '?v=4'; // raise it when the pictures or films are made again
/** A film with no sound over its own first frame. `when`: the button that chooses it. */
const film = (name, w, h, when = '') => `<video data-src="${IMG}/${name}.mp4${V}"${when ? ` data-when="${when}"` : ''} width="${w}" height="${h}" muted loop playsinline preload="none" disablepictureinpicture disableremoteplayback tabindex="-1" aria-hidden="true"></video>`;
const HOLD = '<button type="button" class="hold" hidden aria-label="Pause the films" data-label="Play the films"><i></i></button>';
const pic = (name, w, h, alt) => `<div class="film"><img src="${IMG}/${name}.webp${V}" width="${w}" height="${h}" loading="lazy" decoding="async" alt="${alt}">${film(name, w, h)}${HOLD}</div>`;

const STYLE = `<style>
html{scroll-behavior:smooth;scroll-padding-top:12px}
main h1,main h2{font-weight:800;font-stretch:112%;letter-spacing:-.02em;line-height:1.05;text-wrap:balance;margin:0}
main h1{font-size:clamp(36px,3.7vw,54px)}main h2{font-size:clamp(30px,3.3vw,46px)}main h3{font-size:22px;font-weight:700;letter-spacing:-.01em;line-height:1.2;margin:0}
main p{font-size:17px;max-width:56ch;margin:14px 0 0;text-wrap:pretty}main img{display:block;max-width:100%;height:auto}
.band{padding:clamp(56px,7vw,104px) var(--side)}
.paper{background:var(--paper);color:var(--ink)}.paper p{color:#363a33}.paper :focus-visible,.lime :focus-visible{outline-color:var(--ink)}
.site .go{background:var(--lime);color:var(--ink);border-radius:999px;padding:10px 20px}
/* The first picture: the room, and the screen on the counter in three states. */
.hero{position:relative;overflow:hidden;--h:clamp(520px,42vw,690px);height:var(--h)}
.room{position:absolute;left:0;bottom:0;width:max(100%,calc(var(--h)*2.0387));aspect-ratio:2202/1080}
.room img{width:100%;height:100%}.room::after{content:"";position:absolute;inset:0;background:linear-gradient(90deg,#0B0E0Ad9,#0B0E0A8c 34%,#0B0E0A00 48%)}
.room .on{position:absolute;left:41.099%;top:44.907%;width:24.977%;aspect-ratio:550/375;opacity:0;visibility:hidden;transition:opacity .45s}.room .on img{position:absolute;inset:0}
.hero:has(#show-customer:checked) .customer,.hero:has(#show-kitchen:checked) .kitchen,.hero:has(#show-music:checked) .music{opacity:1;visibility:visible}
/* The films: over the still, and only once they are running. */
.film{position:relative}.film video,.room video{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;opacity:0;transition:opacity .3s;pointer-events:none}video.on-air{opacity:1!important}
.room .on video{clip-path:polygon(3.7% 4.9%,93.600% 4.9%,96.800% 94%,5.2% 95.100%)}
.room .leaves{position:absolute;left:71.753%;top:9.259%;width:28.247%;aspect-ratio:622/400}.room .leaves video{-webkit-mask:linear-gradient(90deg,#0000,#000 8%),linear-gradient(#0000,#000 8% 92%,#0000);mask:linear-gradient(90deg,#0000,#000 8%),linear-gradient(#0000,#000 8% 92%,#0000);-webkit-mask-composite:source-in;mask-composite:intersect}
.hold{position:absolute;z-index:2;right:12px;bottom:12px;width:44px;height:44px;padding:0;border:0;border-radius:50%;background:#0B0E0Ae6;cursor:pointer;display:grid;place-items:center}.hold[hidden]{display:none}.hold:hover{background:#262d21}.hold:focus-visible{border-radius:50%;outline:3px solid var(--lime);outline-offset:2px}
.hold i{width:14px;height:16px;border:solid var(--paper);border-width:0 5px}.hold.held i{width:0;height:0;border-width:9px 0 9px 15px;border-color:transparent transparent transparent var(--paper);margin-left:4px}
.say{position:relative;z-index:1;width:calc(var(--h)*.79 - var(--side) - 20px);min-width:min(39.5vw - var(--side),100%);max-width:520px;margin-left:var(--side);height:100%;display:flex;flex-direction:column;justify-content:center;padding-bottom:20px}.say p{font-size:19px;color:#ebe8de}
.pick{position:absolute;z-index:1;margin:0;padding:0;border:0;min-width:0;left:calc(max(100%,var(--h)*2.0387)*.5365);bottom:22px;transform:translateX(-50%)}
.pick legend{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}.pick div{display:flex;gap:4px;background:#0B0E0Ae6;border-radius:999px;padding:5px}
.pick label{display:flex;align-items:center;justify-content:center;text-align:center;min-height:44px;padding:0 18px;border-radius:999px;font-weight:600;font-size:16px;line-height:1.1;cursor:pointer;white-space:nowrap}
.pick .hold{position:static;flex:none;background:none}.pick .hold:hover{background:#262d21}
.start{display:flex;flex-wrap:wrap;gap:12px;margin-top:26px}.start .btn{min-height:52px;font-size:17px}
.pick label:hover{background:#262d21}.pick input{position:absolute;opacity:0;width:1px;height:1px;padding:0}.pick label:has(:checked){background:var(--paper);color:var(--ink)}.pick label:has(:focus-visible){outline:3px solid var(--lime);outline-offset:2px}
/* Two ways in, the same size. */
.lime{background:var(--lime);color:var(--ink)}.lime p{color:var(--ink)}
.ways{padding:clamp(34px,3.4vw,52px) var(--side) 26px}.two{display:grid;grid-template-columns:1fr 1fr;gap:clamp(28px,6vw,96px)}.two>div{display:flex;flex-direction:column;align-items:flex-start}.two>div+div{position:relative}
.two>div+div::before{content:"";position:absolute;left:calc(clamp(28px,6vw,96px)/-2);top:0;bottom:0;width:2px;background:#0B0E0A40}
.ways h2{font-size:clamp(24px,2.1vw,30px)}.ways p{margin:8px 0 20px}.ways form{display:flex;gap:10px;width:100%;max-width:460px;margin-top:auto}.ways form input{flex:1;min-width:0;height:56px;background:#fff;color:var(--ink);border:2px solid var(--ink);border-radius:999px;padding:0 22px;font-size:20px}.ways ::placeholder{color:#6b6f66;opacity:1}
.btn.ink{background:var(--ink);color:var(--paper);min-height:56px;padding:0 28px;font-size:18px}.btn.ink:hover{background:#23291f}.two .btn.big{margin-top:auto}
.ways .need{font-size:15px;max-width:none;margin:26px 0 0;padding-top:16px;border-top:2px solid #0B0E0A40}
/* Music */
.music-band{display:grid;grid-template-columns:minmax(0,7fr) minmax(0,5fr);align-items:stretch}.music-band>.film,.alexa>.film{min-height:560px}.music-band .film img,.alexa .film img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}
.music-band>div:not(.film){padding:clamp(48px,6vw,96px) var(--side) clamp(48px,6vw,96px) clamp(28px,5vw,80px);align-self:center}
.svc{margin:34px 0 0;padding:0;list-style:none}.svc li{padding:20px 0;border-top:2px solid #0B0E0A1f}.svc p{margin:12px 0 0;font-size:16px}.svc .mark{display:flex;align-items:center;gap:11px;height:32px;font-weight:700;font-size:22px}.svc .mark img{height:32px;width:auto}
/* Screens */
.head{display:grid;grid-template-columns:minmax(0,7fr) minmax(0,5fr);gap:16px 64px;align-items:end;margin-bottom:clamp(30px,4vw,52px)}.head p{margin:0}
.pair{display:grid;grid-template-columns:1fr 1fr;gap:clamp(20px,2.4vw,36px)}figure{margin:0}figure img{width:100%}figure .film{border-radius:6px;overflow:hidden}figcaption{padding-top:20px}figcaption p{margin-top:8px}
/* Alexa */
.alexa{display:grid;grid-template-columns:minmax(0,5fr) minmax(0,6fr);gap:0;align-items:stretch}.alexa>.film{order:2}
.alexa>div:not(.film){padding:clamp(48px,6vw,96px) clamp(28px,5vw,80px) clamp(48px,6vw,96px) var(--side)}.alexa .logo{width:76px;height:76px;margin:0 0 26px;background:#fff;border-radius:18px;padding:7px}
.ask{list-style:none;margin:28px 0 0;padding:0}.ask li{font-size:clamp(20px,1.75vw,25px);font-weight:600;line-height:1.3;padding:16px 0;border-top:2px solid #0B0E0A1f;text-wrap:balance}
/* The Vesopa Reader: a band like Music's, on the dark. */
.reader .film{overflow:hidden}.reader h2+p{font-size:18px}.reader .size{list-style:none;margin:30px 0 0;padding:0}.reader .size li{padding:14px 0;border-top:2px solid #f2efe626;font-size:18px;font-weight:600}
.reader .yet{font-size:16px;margin:0;padding-top:16px;border-top:2px solid #f2efe626}.reader .btn{margin-top:26px;min-height:52px;font-size:17px}.reader .btn[hidden]{display:none}.reader .btn[aria-busy]{opacity:.6;cursor:progress}
.reader .film>canvas{position:absolute;inset:0;width:100%;height:100%;cursor:grab}.reader .film>canvas:active{cursor:grabbing}.reader .film>canvas:focus-visible{outline-offset:-6px}
.reader .in3d{background:radial-gradient(closest-side,#414b3f,#0B0E0A)}.reader .in3d>:not(canvas,.hint){display:none}
.reader .hint{position:absolute;z-index:1;left:0;right:0;bottom:20px;margin:0;max-width:none;text-align:center;font-size:16px;font-weight:600;color:var(--paper);pointer-events:none;display:none;transition:opacity .3s}.reader .in3d .hint{display:block}.reader .turned .hint{opacity:0}
/* How to start */
.steps{list-style:none;counter-reset:s;margin:clamp(30px,4vw,52px) 0 0;padding:0;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:clamp(24px,4vw,60px)}.steps li{counter-increment:s;border-top:4px solid var(--ink);padding-top:18px}
.steps li::before{content:counter(s);display:block;font-weight:800;font-stretch:120%;font-size:64px;line-height:1;letter-spacing:-.03em;margin-bottom:14px}.steps p{margin-top:8px}
.last{display:flex;flex-wrap:wrap;gap:14px 28px;align-items:center;margin-top:clamp(32px,4vw,52px)}.last a:not(.btn){color:var(--ink);font-weight:600;font-size:18px;text-underline-offset:4px;padding:12px 0}
@media(max-width:1079px){
.hero{height:auto;--h:0px}.say{width:auto;min-width:0;max-width:none;margin:0;height:auto;padding:14px var(--side) 28px}.say h1,.say p{max-width:640px}
.room{position:relative;width:100%;aspect-ratio:1000/620}.room::after,.room .leaves{display:none}.room .on{left:16.5%;top:20.161%;width:55%}
.pick{position:static;transform:none;padding:14px var(--side) 18px}.pick div{background:#1b2117;border-radius:16px}.pick label{flex:1 1 0;min-width:0;white-space:normal;padding:6px;border-radius:12px;font-size:15px}
.music-band,.alexa{grid-template-columns:minmax(0,1fr)}.music-band>.film,.alexa>.film{min-height:0;aspect-ratio:3/2;order:0}.music-band>div:not(.film),.alexa>div:not(.film){padding:44px var(--side) 56px}.head{grid-template-columns:minmax(0,1fr)}}
@media(max-width:940px){.site nav a.at{display:none}}
@media(max-width:760px){
.reader .hint{text-align:left;left:20px;bottom:16px}
.two,.pair,.steps{grid-template-columns:minmax(0,1fr)}.two>div+div{padding-top:28px}.two>div+div::before{left:0;right:0;top:0;bottom:auto;width:auto;height:2px}
.ways form input{font-size:17px;padding:0 16px;letter-spacing:.14em}.ways .btn.ink{padding:0 22px}.pair{gap:40px}.steps li{display:grid;grid-template-columns:54px 1fr}.steps li::before{font-size:46px;grid-row:1/3}.steps{gap:26px}.last .btn,.two .btn.big{width:100%}}
@media(max-width:520px){.site .go{display:none}}@media(max-width:360px){.site{gap:12px}.pick label{font-size:13px;padding:6px 3px}}
</style>`;

/** `base`: where this site is mounted. `canSignIn`: Connect with Vesopa is set up. */
function homePage(base, { canSignIn = false } = {}) {
  // Signing in comes back to PLAY_HOST, so it starts there too.
  const own = base ? `https://${PLAY_HOST}` : '';
  const vesopa = `${own}/connect/vesopa`;
  const show = [['customer', 'Customer Display'], ['kitchen', 'Kitchen Display'], ['music', 'Music']];
  return shell('Vesopa Play: music and screens for your venue', `<section class="hero">
<div class="say"><h1>Music and screens for your venue</h1>
<p>Play your own music from the till or your phone. Show orders and bills on an Echo Show, a Google TV or a Chromecast.</p>
<div class="start"><a class="btn main" href="/guide">How to use it</a><a class="btn ghost" href="#connect">Connect now</a></div></div>
<div class="room"><picture><source media="(max-width:1079px)" srcset="${IMG}/hero-small.webp" width="1000" height="620"><source srcset="${IMG}/hero-1440.webp 1440w, ${IMG}/hero.webp 2000w" sizes="100vw"><img src="${IMG}/hero-1440.webp" width="1440" height="706" fetchpriority="high" alt="A small screen on a café counter, beside Welsh cakes and daffodils."></picture>
<div class="leaves">${film('hero-leaves', 622, 400)}</div><div class="on customer">${film('glass-bill', 660, 450, 'show-customer')}</div>
<div class="on kitchen"><img src="${IMG}/glass-orders.webp${V}" width="660" height="450" alt="The same screen with the kitchen's orders.">${film('glass-orders', 660, 450, 'show-kitchen')}</div><div class="on music"><img src="${IMG}/glass-song.webp${V}" width="660" height="450" alt="The same screen with the song that is playing.">${film('glass-song', 660, 450, 'show-music')}</div></div>
<fieldset class="pick"><legend>What this screen shows</legend><div>${show.map(([id, label], i) => `<label><input type="radio" name="show" id="show-${id}"${i ? '' : ' checked'}>${label}</label>`).join('')}${HOLD}</div></fieldset>
</section>
<section class="lime ways" id="connect" aria-label="Connect your venue"><div class="two">
<div><h2>Have a code?</h2><p>In Vesopa Play, on the till or in Vesopa Go, choose to use a phone instead. Type the code it shows.</p>
<form action="${base}/connect" method="get"><input name="code" maxlength="10" autocomplete="off" autocapitalize="characters" spellcheck="false" placeholder="ABCD2345" aria-label="Code from the till" required><button class="btn ink" type="submit">Continue</button></form></div>
${canSignIn ? `<div><h2>No code?</h2><p>Sign in with your Vesopa account and choose your venue.</p><a class="btn ink big" href="${vesopa}">Connect with Vesopa</a></div>` : ''}
</div><p class="need">Vesopa Play is made by Vesopa for venues that use our tills. You sign in to Spotify, Apple or Amazon on their own pages. We never ask for those passwords. Spotify Premium or an Apple Music subscription is needed. Music is played under your own account.</p></section>
<section class="paper music-band" id="music">${pic('bar', 1400, 1005, 'A speaker on a shelf in a pub, with the bar and a fire behind it.')}
<div><h2>Your own music, from the till</h2><p>Connect the venue's account once. Then the team can choose the music, skip a song or turn it down, from the till or Vesopa Go.</p>
<ul class="svc"><li><div class="mark"><img src="/play-assets/spotify-logo-black.svg" alt="Spotify" width="117" height="32"></div><p>Plays on any speaker that has Spotify: the bar, the garden or the till itself.</p></li>
<li><div class="mark"><img src="/play-assets/apple-music-icon.svg" alt="" width="32" height="32"><span data-no-tr>Apple Music</span></div><p>Plays on the device where you connect it, and from an iPhone, iPad or Mac on AirPlay speakers.</p></li></ul></div></section>
<section class="band" id="screens"><div class="head"><h2>Screens you may already own</h2><p>Vesopa Go lists the Google TVs, the Chromecasts and the Echos you have connected. Tap one and choose what it shows.</p></div>
<div class="pair"><figure>${pic('kitchen', 1200, 1032, 'A TV on a kitchen wall showing six orders, above plates ready to go out.')}<figcaption><h3>Kitchen Display</h3><p>Orders appear as the till sends them. Rushed ones turn amber.</p></figcaption></figure>
<figure>${pic('customer', 1200, 1032, 'A TV above a café counter showing which order numbers are ready to collect.')}<figcaption><h3>Customer Display</h3><p>The bill as it is rung up, then the numbers ready to collect. Your adverts play in between.</p></figcaption></figure></div></section>
<section class="paper alexa" id="alexa"><div><img class="logo" src="/play-assets/alexa-logo.png" alt="Alexa" width="76" height="76" loading="lazy"><h2>Ask Alexa for a screen</h2>
<ul class="ask" lang="en" data-no-tr><li>“Alexa, open Customer Display”</li><li>“Alexa, kitchen display”</li><li>“Alexa, display music”</li></ul>
<p>Open it once. Then say the screen you want, or touch it.</p>
<p>An Echo with no screen, such as an Echo Pop, rings a bell for each new order when it is told to open Kitchen Display.</p>
<div class="last"><a class="btn ink" href="${own}/alexa">Connect Alexa</a><a href="/guide#alexa">How to set up Alexa</a></div></div>${pic('bell', 1200, 884, 'A small round speaker on a slate shelf beside a café kitchen.')}</section>
<section class="music-band reader" id="reader">${pic('reader', 1400, 1006, 'The Vesopa Reader, a slim black reader with green lights, on an oak counter beside a cup of coffee.').replace('<div class="film">', '<div class="film" data-label="The Vesopa Reader in 3D. Drag to turn it, or use the arrow keys."><p class="hint" aria-hidden="true">Drag to turn</p>')}
<div><h2>Next: a reader for members' cards</h2><p>The Vesopa Reader is a slim reader of our own, for the counter or the door. A member taps their card, and Vesopa adds their points or checks them in.</p>
<ul class="size"><li data-no-tr>110 × 62 × 10 mm</li><li>Its own battery, charged by USB-C</li></ul>
<p class="yet">It is still being developed, so you cannot buy one yet. This is the design.</p>
<button type="button" class="btn ghost" id="turn" hidden data-src="${IMG}/reader-3d.js${V}" data-label="Back to the picture">Turn it in 3D</button></div></section>
<section class="lime band" id="start"><h2>How to start</h2>
<ol class="steps"><li><h3>Open Vesopa Play</h3><p>It is on the till and in Vesopa Go.</p></li><li><h3>Connect your music</h3><p>${canSignIn ? 'Type the code here, or sign in with Vesopa. Then sign in to Spotify or Apple Music.' : 'Type the code here. Then sign in to Spotify or Apple Music.'}</p></li><li><h3>Choose where it goes</h3><p>Pick a speaker for the music, and a TV or an Echo for the orders and bills.</p></li></ol>
<div class="last">${canSignIn ? `<a class="btn ink" href="${vesopa}">Connect with Vesopa</a>` : ''}<a href="/guide">Every step, in the guide</a><a href="#connect">Type a code</a><a href="https://go.vesopa.com/">New to Vesopa? See Vesopa Go</a></div></section>`, {
    canonical: '/', wide: true, head: STYLE,
    nav: '<a class="at" href="#music">Music</a><a class="at" href="#screens">Screens</a><a class="at" href="#alexa">Alexa</a><a class="at" href="#reader">Reader</a>',
    cta: '<a class="go" href="#connect">Connect</a>',
    script: '<script src="/play-assets/films.js?v=1" defer></script><script src="/play-assets/reader.js?v=1" defer></script>',
  });
}

module.exports = { homePage };
