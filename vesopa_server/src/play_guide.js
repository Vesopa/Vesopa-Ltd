/**
 * play.vesopa.com/guide (owner, 2026-12-23: "Where is the instructions to find
 * out how to use and connect play.vesopa.com"): every step, in order, in the
 * words on the buttons.
 *
 * A name in <b> is a button or page exactly as the till, Vesopa Go, the back
 * office or this site writes it. When one changes, change it here:
 *   vesopa_epos/lib/ui/play_page.dart, functions_page.dart
 *   vesopa_go/lib/ui/pages/play_page.dart, play_player.dart, play_covers.dart,
 *   play_controls.dart, play_settings.dart, play_speakers.dart, play_screens.dart,
 *   play_screens_panel.dart, play_alexa.dart
 *   public/play.js (back office), play_site.js, play_connect.js, alexa_pages.js
 * What is said to Alexa stays English (data-no-tr); Vesopa Go's names in Welsh
 * are the app's own (vesopa_go/assets/translations/cy.json).
 */
'use strict';

const { shell } = require('./play_site');

const STYLE = `<style>
html{scroll-behavior:smooth;scroll-padding-top:24px}
main h1,main h2{font-weight:800;font-stretch:112%;letter-spacing:-.02em;line-height:1.06;text-wrap:balance;margin:0}
main h1{font-size:clamp(36px,4.4vw,60px);max-width:16ch}main h2{font-size:clamp(28px,2.7vw,38px)}main h3{font-size:20px;font-weight:700;line-height:1.25;letter-spacing:-.005em;margin:26px 0 0}
main p,main li{font-size:18px;line-height:1.5}main p{max-width:60ch;margin:12px 0 0;text-wrap:pretty}
.top{padding:clamp(28px,4vw,60px) var(--side) clamp(36px,4.4vw,64px)}.top p{font-size:19px;color:#ebe8de}
.doc{background:var(--paper);color:var(--ink);padding:clamp(28px,4vw,64px) var(--side) clamp(56px,7vw,104px);display:grid;grid-template-columns:minmax(0,270px) minmax(0,720px);gap:clamp(32px,6vw,96px)}
.doc p{color:#363a33}.doc a{color:var(--ink);text-underline-offset:4px}.doc :focus-visible{outline-color:var(--ink)}
.jump ol{list-style:none;margin:0;padding:0;border-top:2px solid var(--ink)}.jump li{border-bottom:1px solid #0B0E0A2e}.jump a{display:flex;align-items:center;min-height:46px;padding:9px 0;font-weight:600;font-size:16px;line-height:1.25;text-decoration:none}.jump a:hover{text-decoration:underline;text-decoration-thickness:2px}
@media(min-width:980px){.jump ol{position:sticky;top:24px}}
.doc section+section{margin-top:clamp(48px,5vw,76px);padding-top:clamp(28px,3vw,40px);border-top:4px solid var(--ink)}
.do{list-style:none;counter-reset:n;margin:22px 0 0;padding:0}.do li{counter-increment:n;position:relative;padding:0 0 18px 56px;min-height:52px}.do li::before{content:counter(n);position:absolute;left:0;top:-5px;font-weight:800;font-stretch:120%;font-size:36px;line-height:1;letter-spacing:-.03em}
.doc b{font-weight:700;background:#A5C71552;border-radius:4px;padding:1px 5px;-webkit-box-decoration-break:clone;box-decoration-break:clone}
.doc ul:not(.say){margin:16px 0 0;padding-left:22px}.doc ul:not(.say) li{padding:5px 0}.doc ul:not(.say) li::marker{color:var(--olive)}
.note{border-left:5px solid var(--lime);padding:2px 0 2px 16px;margin-top:20px!important}
.both{display:grid;grid-template-columns:1fr 1fr;gap:8px 44px}.both h3{display:flex;align-items:center;gap:10px;min-height:32px}.both h3 img{height:30px;width:auto}.both .do li{padding-left:44px}.both .do li::before{font-size:30px;top:-2px}
.say{list-style:none;margin:20px 0 0;padding:0}.say li{font-weight:700;font-size:clamp(20px,2vw,24px);line-height:1.3;padding:13px 0;border-top:2px solid #0B0E0A1f}
.fix h3{padding-top:20px;border-top:2px solid #0B0E0A1f}.fix h3:first-of-type{border-top:0;padding-top:0}.fix p{margin-top:6px}
.end-go{display:flex;flex-wrap:wrap;gap:12px;margin-top:30px}.end-go .btn{min-height:54px;font-size:17px}.btn.ink{background:var(--ink);color:var(--paper)}.btn.ink:hover{background:#23291f}.btn.line{border:2px solid var(--ink)}
@media(max-width:979px){.doc{grid-template-columns:minmax(0,1fr)}}
@media(min-width:560px) and (max-width:979px){.jump ol{display:grid;grid-template-columns:1fr 1fr;gap:0 32px}}
@media(max-width:640px){.both{grid-template-columns:minmax(0,1fr)}.end-go .btn{width:100%}}
</style>`;

const steps = (...xs) => `<ol class="do">${xs.map((x) => `<li>${x}</li>`).join('')}</ol>`;

/** `base`: where this site is mounted. `canSignIn`: Connect with Vesopa is set up. */
function guidePage(base, { canSignIn = false } = {}) {
  const home = base || '/';
  const parts = [
    ['open', 'Open Vesopa Play', `<p>You need Vesopa EPOS or Vesopa Go, already signed in to your venue.</p>
<ul><li>On the till, press <b>Functions</b>, then <b>Vesopa Play</b>.</li><li>In Vesopa Go, open <b>Settings</b>, then <b>Screens, TVs and music</b>, then <b>Vesopa Play (Music)</b>.</li></ul>
<p class="note">Does it say it is switched off? An admin turns it on in the back office, under <b>Vesopa Play (Music)</b>.</p>`],
    ['need', 'What each one needs', `<ul><li>For Spotify: a Spotify Premium account. A free account connects, but Spotify does not let other apps control it.</li><li>For Apple Music: an Apple Music subscription.</li><li>For a TV: a Google TV, or a TV with a Chromecast, and Vesopa Go on the same Wi-Fi.</li><li>For Alexa: an Echo and its Amazon account.</li></ul>`],
    ['code', 'Connect your music with a code', `${steps('In Vesopa Play on the till, press <b>Use a phone instead</b>. In Vesopa Go, press <b>Use another phone instead</b>. A code and a QR code appear.',
    'Take the phone that has the venue\'s Spotify or Apple Music. Scan the QR code. Or open play.vesopa.com, type the code under “Have a code?” and press <b>Continue</b>.',
    'Press <b>Connect with Spotify</b> or <b>Connect with Apple Music</b>. You can connect both.')}
<p class="note">The code works for 15 minutes. After that, make a new one the same way.</p>
<p>On your own till or phone you can skip the code: press <b>Connect with Spotify</b> in Vesopa Play and sign in there.</p>`],
    ...(canSignIn ? [['vesopa', 'Connect your music without a code', `${steps(`On any phone or computer, open <a href="${home}">play.vesopa.com</a> and press <b>Connect with Vesopa</b>.`,
      'Sign in with the account you use for the back office.', 'If you look after more than one venue, choose the venue.', 'Press <b>Connect with Spotify</b> or <b>Connect with Apple Music</b>.')}`]] : []),
    ['sign-in', 'On Spotify’s or Apple’s own page', `<p>You sign in on their page, not ours. Vesopa never sees your music password.</p>
<div class="both"><div><h3><img src="/play-assets/spotify-logo-black.svg" alt="Spotify" width="110" height="30"></h3>${steps('Sign in with the venue’s Spotify account.', 'Spotify lists what Vesopa Play may do. Agree to it.', 'You see “Spotify connected”. Go back to the till or Vesopa Go.')}</div>
<div><h3><img src="/play-assets/apple-music-icon.svg" alt="" width="30" height="30"><span data-no-tr>Apple Music</span></h3>${steps('Apple opens a window of its own. Sign in with the Apple Account that has Apple Music.', 'Allow Vesopa Play to use it.', 'The window closes and the page says “Apple Music connected.”')}</div></div>`],
    ['speaker', 'Choose a speaker', `<h3>Spotify</h3>${steps('In Vesopa Play, look under <b>Speakers</b>.', 'Tap the speaker you want. The music plays there.', 'Choose a playlist, or search for a song.')}
<p class="note">Is it not in the list? Open Spotify on that speaker’s own device and play something once. It then appears.</p>
<p>In Vesopa Go, the speaker that is playing is green. Tap the word <b>Speakers</b> to see all of them.</p>
<h3>Apple Music</h3><p>Apple Music plays on the device where it is open. On an iPhone or iPad it plays inside Vesopa Go. To use another speaker, tap <b>Speakers</b>, then <b>Bluetooth and AirPlay</b>. On the till, press <b>Open Apple Music player</b> and leave that page open.</p>`],
    ['player', 'Play, pause and volume', `<p>In Vesopa Go, tap a cover to play it. The black bar at the bottom shows the song, with play, next, shuffle, repeat and the volume. Tap the song to see it large, with <b>Up next</b>.</p>`],
    ['tv', 'Show a screen on a Google TV or Chromecast', `${steps('Switch the TV on. Put the phone or tablet that has Vesopa Go on the same Wi-Fi.', 'In Vesopa Go, open Vesopa Play and look under <b>Screens</b>. For the whole list, press the <b>+</b>.',
    'Under the TV there are three signs. Tap the shop for <b>Customer Display</b>, the ladle for <b>Kitchen Display</b> or the note for <b>Music</b>.', 'With more than one till, choose whose bill the Customer Display shows.')}
<p>To take it off, tap the TV’s picture and choose <b>Stop showing</b>.</p>`],
    ['alexa', 'Set up Alexa', `${steps('In Vesopa Go, open Vesopa Play and press the gear. Open <b>Alexa settings</b> and press <b>Connect Alexa</b>. Or do the same at <a href="/alexa">play.vesopa.com/alexa</a>.',
    'Amazon asks if Vesopa Play may be used on your account. Agree.', 'Go to the Echo and say:')}
<ul class="say" lang="en" data-no-tr><li>“Alexa, open Customer Display”</li></ul>
<h3>Change what the Echo shows</h3><p>Touch the screen and its buttons come up, then go again by themselves. Or, while it is open, say the screen you want:</p>
<ul class="say" lang="en" data-no-tr><li>“Alexa, kitchen display”</li><li>“Alexa, display music”</li><li>“Alexa, customer display”</li></ul>
<p>When nothing is open on the Echo, say it in one go:</p>
<ul class="say" lang="en" data-no-tr><li>“Alexa, ask Customer Display to open Kitchen Display”</li></ul>
<p class="note">To say less, make a routine in the Alexa app: when you say “open kitchen display”, choose Customised, and type “ask customer display to open kitchen display”.</p>
<h3>If it asks for a code</h3>${steps('In Vesopa Go, open Vesopa Play. Beside <b>Screens</b>, press the <b>+</b>, then <b>Link an Echo with a code</b>.', 'Choose what the Echo should show. Six numbers appear.', 'Say the six numbers to the Echo. The code works for 15 minutes.')}
<p>An Echo with no screen, such as an Echo Pop, rings a bell for each new order when it is told to open Kitchen Display.</p>`],
    ['change', 'Change or disconnect the account', `<h3>Use a different Spotify account</h3><p>In Vesopa Go, open Vesopa Play and press <b>Change account</b>, by the account’s name. Choose the account in the Spotify app, or a different one. Is the button not there? Update Vesopa Go first.</p>
<p>You can also do it on another phone. ${canSignIn ? 'Open play.vesopa.com again with a new code, or with <b>Connect with Vesopa</b>. Press <b>Connect a different account on Spotify</b>.' : 'Open play.vesopa.com again with a new code. Press <b>Connect a different account on Spotify</b>.'} In Vesopa Go, the gear in Vesopa Play has <b>Connect with another phone</b>, which makes the code.</p>
<h3>Disconnect Spotify or Apple Music</h3><p>In Vesopa Go, open Vesopa Play and press the gear. Choose <b>Disconnect Spotify</b> or <b>Disconnect Apple Music</b>.</p>
<p>Or in the back office, open <b>Vesopa Play (Music)</b> and press <b>Disconnect</b> beside its name. The music stops being controlled from the tills and Vesopa Go.</p>
<h3>Disconnect Alexa</h3><p>In Vesopa Go, open <b>Alexa settings</b> and press <b>Disconnect</b>, or go to <a href="/alexa">play.vesopa.com/alexa</a>. Every Echo on that Amazon account stops showing the venue.</p>`],
    ['help', 'If something goes wrong', `<div class="fix">
<h3>“That code has expired”</h3><p>Codes work for 15 minutes. Make a new one on the till or in Vesopa Go.</p>
<h3>No speaker is listed</h3><p>Open Spotify on the speaker, phone or computer you want to use, signed in to the same account. A speaker is only listed while it is on.</p>
<h3>“This account is not Premium”</h3><p>Spotify only lets Premium accounts be controlled. Upgrade the account, or connect one that has Premium.</p>
<h3>“This Spotify account can’t be used yet”, or “Spotify has not accepted this account yet”</h3><p>Spotify only lets accounts Vesopa has added use Vesopa Play. Connect another account, or send Vesopa support the email of this one to be added.</p>
<h3>“Spotify asked to be connected again”</h3><p>Spotify asks for a new sign-in every 180 days. Connect it again, the same way as the first time.</p>
<h3>“This Spotify sign-in has expired”</h3><p>The Spotify page was open for too long. Start again from the till, Vesopa Go or the back office.</p>
<h3>Apple’s window does not open</h3><p>Allow pop-up windows for play.vesopa.com in your browser. Then press <b>Connect with Apple Music</b> again.</p>
<h3>The TV is not listed</h3><p>Check the TV is on and on the same Wi-Fi. On an iPhone or iPad, open Settings and allow Local Network for Vesopa Go.</p>
<h3>“Your role does not include connecting the venue’s music”</h3><p>Ask a manager to connect it, or to change your role in the back office.</p>
</div><p>Still not working? <a href="https://go.vesopa.com/support">Ask Vesopa support</a>.</p>
<div class="end-go">${canSignIn ? `<a class="btn ink" href="${home}#connect">Connect your music</a>` : `<a class="btn ink" href="${home}#connect">Type a code</a>`}<a class="btn line" href="/alexa">Connect Alexa</a></div>`],
  ];
  return shell('How to use Vesopa Play', `<div class="top"><h1>How to use Vesopa Play</h1><p>Connect your music, choose a speaker, and show orders and bills on a TV or an Echo. Each part takes a few minutes.</p></div>
<div class="doc"><nav class="jump" aria-label="On this page"><ol>${parts.map(([id, title]) => `<li><a href="#${id}">${title}</a></li>`).join('')}</ol></nav>
<div>${parts.map(([id, title, body]) => `<section id="${id}"><h2>${title}</h2>${body}</section>`).join('\n')}</div></div>`, {
    canonical: '/guide', wide: true, head: STYLE,
    description: 'Step by step: connect Spotify or Apple Music to Vesopa Play, choose a speaker, show orders and bills on a TV, and set up Alexa.',
  });
}

module.exports = { guidePage };
