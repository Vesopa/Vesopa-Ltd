/**
 * The pages people see when they connect Alexa: the consent page the Alexa app
 * opens (alexa_link.js) and play.vesopa.com/alexa (alexa_site.js).
 *
 * An Echo is always drawn as itself, showing what it shows in the venue, so a
 * screen is chosen by its picture. The drawings are ours (echo() below); the
 * Alexa logo is Amazon's, unaltered, on white; the Vesopa Go icon draws itself
 * beside it, the same movement the Echo opens with (play_alexa_screens.js).
 * No script: every control is a link, a form or a <details>, and what moves is
 * CSS that stands still for people who ask for less motion.
 */
'use strict';

const { shell, esc, ART } = require('./play_site');

const ROLES = [
  { role: 'kitchen', short: 'Kitchen', label: 'Kitchen Display', does: 'Orders as they come in. Say "order 12 is ready" to clear one.' },
  { role: 'customer', short: 'Customer', label: 'Customer Display', does: 'The bill as it is rung up, order numbers to collect, and your adverts.' },
  { role: 'nowplaying', short: 'Now playing', label: 'Now playing', does: "The venue's music, with buttons to skip, like or turn it down." },
];
const SOUNDS = { role: 'sounds', short: 'Order sounds', label: 'Order sounds' };
/** What this Echo can be; one with no screen plays the music or rings for orders. */
const choicesFor = (d) => (d.screen === false ? [{ role: 'nowplaying', short: 'Music' }, SOUNDS] : ROLES);

const STYLE = `<style>
:root{--side:max(20px,calc((100vw - 1000px)/2))}main{max-width:1040px;padding-top:32px}footer{max-width:1040px}
main.narrow,.narrow main{max-width:480px}
h1{font-weight:800;font-size:clamp(30px,5.4vw,46px);line-height:1.04;letter-spacing:-.02em;text-wrap:balance;margin:0 0 14px}
h2{font-size:21px;font-weight:800;letter-spacing:-.01em;margin:0}
p{max-width:60ch}.btn{padding:14px 22px;justify-content:center}.btn:hover{filter:brightness(1.08)}
.btn.ghost:hover{background:#1b2117;filter:none}
:focus-visible{outline:3px solid var(--paper);outline-offset:3px;border-radius:10px}.btn:focus-visible{border-radius:999px}
form{margin:0}label{font-weight:600}
select,input.text{font:600 16px Archivo,system-ui,sans-serif;letter-spacing:0;text-transform:none;padding:12px 14px;border-radius:12px;border:1px solid #3a4532;background:#0f130d;color:var(--paper);width:100%;min-width:0}
.echo{display:block;width:100%;height:auto}.echo text{font-family:Archivo,system-ui,sans-serif}
.pair{display:flex;align-items:center;margin:0 0 26px}.pair span,.pair svg{display:block;width:72px;height:72px;border-radius:17px}
.pair span{background:#fff;display:grid;place-items:center;animation:rise .5s .9s cubic-bezier(.2,.8,.2,1) backwards}.pair img{width:62px;height:auto}
.pair i{position:relative;width:52px;height:2px;background:var(--lime);transform-origin:left;animation:join .35s .75s cubic-bezier(.2,.8,.2,1) backwards}
.pair i::after{content:"";position:absolute;top:-3px;left:-4px;width:8px;height:8px;border-radius:50%;background:var(--lime);opacity:0;animation:pulse 1.1s 1.5s cubic-bezier(.5,0,.3,1) 2}
.mark .ring{stroke-dasharray:1;animation:draw .9s cubic-bezier(.4,0,.2,1) backwards}.mark .dot{transform-origin:512px 512px;animation:orbit .9s cubic-bezier(.4,0,.2,1) backwards}
.mark .v{animation:lift .5s .35s cubic-bezier(.2,.8,.2,1) backwards}.mark .v+.v{animation-delay:.47s}.mark .v+.v+.v{animation-delay:.59s}
@keyframes draw{from{stroke-dashoffset:1;opacity:0}20%{opacity:1}}@keyframes orbit{from{transform:rotate(312deg)}}@keyframes lift{from{opacity:0;transform:translateY(190px)}}
@keyframes join{from{transform:scaleX(0)}}@keyframes rise{from{opacity:0;transform:scale(.8)}}@keyframes pulse{0%{left:-4px;opacity:1}85%{opacity:1}100%{left:48px;opacity:0}}
.hero{display:grid;grid-template-columns:minmax(0,5fr) minmax(0,7fr);gap:48px;align-items:center;margin:18px 0 56px}
.stage{display:grid;filter:drop-shadow(0 26px 34px #0008)}.stage .echo{grid-area:1/1;animation:turn 15s infinite backwards}.stage .echo:nth-child(2){animation-delay:5s}.stage .echo:nth-child(3){animation-delay:10s}
@keyframes turn{0%{opacity:0}3%,33.3%{opacity:1}36.3%,100%{opacity:0}}
.stage .new{animation:drop 15s infinite cubic-bezier(.2,.8,.2,1) backwards}.stage .new.b{animation-delay:.18s}.stage .new.c{animation-delay:.36s}
.stage .echo:nth-child(2) .new{animation-delay:5s}.stage .echo:nth-child(2) .new.b{animation-delay:5.5s}.stage .echo:nth-child(3) .new{animation-delay:10s}
@keyframes drop{0%,2%{opacity:0;transform:translateY(26px)}6%,100%{opacity:1;transform:none}}
.stage .fill{transform-origin:146px 0;animation:fill 5s linear infinite}@keyframes fill{from{transform:scaleX(.55)}}
.looks{display:grid;grid-template-columns:repeat(2,minmax(0,280px));gap:16px;margin:4px 0 18px}.looks label{position:relative;display:block;border:2px solid #273021;border-radius:18px;padding:14px;cursor:pointer}
.looks label:has(:checked){border-color:var(--lime)}.looks label:has(:focus-visible){outline:3px solid var(--paper);outline-offset:3px}.looks input{position:absolute;opacity:0;width:1px;height:1px;padding:0}.looks b{display:block;margin-top:12px}.looks .muted{font-weight:400}
.tick{display:flex;gap:12px;align-items:flex-start;padding:12px 0;font-weight:400;cursor:pointer}.tick input{width:22px;height:22px;letter-spacing:0;padding:0;flex:0 0 auto;accent-color:var(--lime);margin:0}.tick b{display:block}
.unit{transition:border-color .2s}.unit:hover{border-color:#3f4d35}.grid .unit{animation:enter .45s cubic-bezier(.2,.8,.2,1) backwards}.grid .unit:nth-child(2){animation-delay:.07s}.grid .unit:nth-child(3){animation-delay:.14s}
@keyframes enter{from{opacity:0;transform:translateY(18px)}}.note{animation:enter .45s cubic-bezier(.2,.8,.2,1) backwards}
.three{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:26px}.three h2{margin:16px 0 4px}.three p{margin:0;color:#b5b2a8;font-size:15px}
.top{display:flex;align-items:flex-end;justify-content:space-between;gap:20px 32px;flex-wrap:wrap;margin-bottom:26px}.top h1{margin:0}
.venue{display:flex;gap:10px;align-items:flex-end}.venue div{min-width:200px}.venue label{display:block;font-size:14px;color:#b5b2a8;margin-bottom:6px}
.note{background:#1d2611;border-left:4px solid var(--lime);border-radius:0 12px 12px 0;padding:14px 18px;margin:0 0 26px;max-width:none}
.sec{display:flex;align-items:baseline;justify-content:space-between;gap:12px;margin:38px 0 14px}
.sec span{color:#9c9a92;font-size:15px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,300px),1fr));gap:20px;align-items:start}
.unit{background:#151a13;border:1px solid #273021;border-radius:20px;padding:20px}
.unit h3{margin:16px 0 2px;font-size:18px;overflow-wrap:anywhere}.unit .muted{margin:0}
.pick{display:grid;grid-template-columns:repeat(3,1fr);gap:4px;background:#0c0f0a;border-radius:14px;padding:4px;margin:16px 0 12px}
.pick button{font:600 14px/1.15 Archivo,system-ui,sans-serif;color:#d9d6cc;background:none;border:0;border-radius:10px;padding:0 4px;min-height:44px;cursor:pointer}
.pick button:hover{background:#1b2117}.pick button[aria-pressed=true]{background:var(--lime);color:var(--ink)}
details>summary{cursor:pointer;color:#c9c6bc;font-weight:600;font-size:15px;min-height:44px;display:flex;align-items:center;list-style:none}
details>summary::-webkit-details-marker{display:none}details>summary::after{content:"";width:7px;height:7px;margin-left:10px;border:solid currentColor;border-width:0 2px 2px 0;transform:rotate(45deg) translateY(-2px)}
details[open]>summary::after{transform:rotate(225deg) translate(-3px,-1px)}
.more{display:grid;gap:10px;padding:4px 0 4px}.more .row{flex-wrap:nowrap}
.panel{background:#151a13;border:1px solid #273021;border-radius:20px;padding:24px}
.acct{display:flex;gap:6px 18px;align-items:center;flex-wrap:wrap;padding:14px 0;border-bottom:1px solid #273021}.acct:first-child{padding-top:0}
.acct .t{flex:1 1 220px;min-width:0}.acct b{display:block;overflow-wrap:anywhere}.acct details[open]{flex-basis:100%}
.start{display:grid;grid-template-columns:minmax(0,7fr) minmax(0,5fr);gap:32px;align-items:center;margin-bottom:12px}
.start h2{font-size:26px;margin-bottom:8px}.start .btn{margin-top:8px}
ol{padding-left:22px;margin:8px 0;line-height:1.7;color:#d9d6cc}
.end{display:flex;gap:16px;align-items:center;justify-content:space-between;flex-wrap:wrap;margin-top:44px;padding-top:20px;border-top:1px solid #273021}
.can{list-style:none;padding:0;margin:8px 0 26px}.can li{display:grid;grid-template-columns:92px 1fr;gap:16px;align-items:center;padding:12px 0;border-top:1px solid #222a1d;line-height:1.35}
.can li:last-child{border-bottom:1px solid #222a1d}
.ask .btn{width:100%;margin-top:12px;padding:16px}.ask label{display:block;margin:0 0 8px}.ask select{margin-bottom:22px;font-size:18px;padding:15px 16px}.ask .who{font-size:21px;font-weight:800;margin:0 0 18px}
@media(max-width:760px){.hero,.start{grid-template-columns:minmax(0,1fr);gap:28px;margin-top:4px}.hero{margin-bottom:40px}.start .echo{order:-1}
.three{grid-template-columns:minmax(0,1fr);gap:30px}.three div{display:grid;grid-template-columns:128px 1fr;gap:0 18px;align-items:center}.three .echo{grid-row:1/3}.three h2{margin:0;align-self:end}.three p{align-self:start}
.venue{width:100%}.venue div{flex:1}.panel{padding:20px}.hero .btn,.start .btn{width:100%}.looks{gap:10px}.looks label{padding:10px}}
@media(prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important;transition:none!important}.stage .echo+.echo{display:none}}
</style>`;

/**
 * An Echo Show, drawn, with what it shows for `role` on its screen, in the
 * venue's look (play_alexa_settings.js): its colour, and its logo at the top.
 * What is marked `new` arrives when the picture is on the moving stage.
 */
function echo(role, { accent = '#A5C715', logo = null } = {}) {
  const deep = accent === '#A5C715' ? '#5E7A0E' : '#2c3525';
  const bar = (x, y, w, fill = '#3a4532', h = 6) => `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${h / 2}" fill="${fill}"/>`;
  const t = (x, y, size, fill, s, extra = '') => `<text x="${x}" y="${y}" font-size="${size}" font-weight="800" fill="${fill}"${extra}>${s}</text>`;
  const ticket = (x, n, tone, lines, step = '') => `<g class="new ${step}"><rect x="${x}" y="46" width="80" height="102" rx="7" fill="#1a2015"/><path d="M${x} 53a7 7 0 0 1 7-7h66a7 7 0 0 1 7 7v17h-80z" fill="${tone}"/>${t(x + 9, 64, 15, '#0B0E0A', n)}${lines.map((w, i) => bar(x + 9, 82 + i * 15, w, '#c9c6bc')).join('')}</g>`;
  const inside = {
    kitchen: `${t(24, 37, 12, accent, 'Orders')}${ticket(24, '12', '#FFB84D', [52, 60, 40, 48])}${ticket(112, '13', accent, [60, 44, 54], 'b')}${ticket(200, '14', accent, [48, 58], 'c')}`,
    customer: `${t(24, 37, 12, accent, 'Ready for collection')}<g class="new">${t(24, 90, 50, accent, '41')}</g><g class="new b">${t(24, 142, 50, accent, '42')}</g><rect x="164" y="26" width="1.5" height="122" fill="#2c3525"/>${t(182, 37, 12, '#F2EFE6', 'Being made')}${t(182, 74, 28, '#F2EFE6', '43')}${t(182, 108, 28, '#F2EFE6', '44')}${t(182, 142, 28, '#F2EFE6', '45')}`,
    nowplaying: `<rect x="28" y="36" width="100" height="100" rx="6" fill="${deep}"/><circle cx="78" cy="86" r="34" fill="${accent}"/><circle cx="78" cy="86" r="11" fill="#0B0E0A"/>${bar(146, 52, 120, '#F2EFE6', 11)}${bar(146, 73, 78, '#8d8b83', 8)}${bar(146, 112, 126, '#2c3525', 5)}<g class="fill">${bar(146, 112, 54, accent, 5)}</g>`,
  }[role] || t(24, 92, 17, '#c9c6bc', 'Choose a screen');
  return `<svg class="echo" viewBox="0 0 304 196" aria-hidden="true" focusable="false"><path d="M66 168h172l22 22a4 4 0 0 1-3 6H47a4 4 0 0 1-3-6z" fill="#1b1f18"/><rect x="1" y="1" width="302" height="174" rx="20" fill="#2a3024"/><rect x="1.500" y="1.500" width="301" height="173" rx="19.500" fill="none" stroke="#475040"/><circle cx="152" cy="8.500" r="2" fill="#0B0E0A"/><rect x="13" y="16" width="278" height="143" rx="7" fill="#0B0E0A"/>${inside}${logo && role !== 'customer' ? `<image href="${esc(logo)}" x="200" y="23" width="80" height="18" preserveAspectRatio="xMaxYMid meet"/>` : ''}</svg>`;
}

/** An Echo with no screen. The bell when it rings for new orders. */
function speaker(role, { accent = '#A5C715' } = {}) {
  return `<svg class="echo" viewBox="0 0 304 196" aria-hidden="true" focusable="false"><path d="M72 150a80 80 0 1 1 160 0q0 18-18 18H90q-18 0-18-18z" fill="#2a3024" stroke="#475040"/><path d="M94 160h116" stroke="${accent}" stroke-width="4" stroke-linecap="round"/>${role === 'sounds'
    ? `<path d="M152 88c-13 0-21 10-21 23v13l-7 9h56l-7-9v-13c0-13-8-23-21-23zm-7 49a7 7 0 0 0 14 0z" fill="${accent}"/>`
    : `<path d="M145 94v30a10 10 0 1 0 6 9v-27h16V94z" fill="${accent}"/>`}</svg>`;
}

// The Vesopa Go icon (public/play-assets/brand/go-icon.svg), in parts that move.
const GO_ICON = '<svg class="mark" viewBox="0 0 1024 1024" aria-hidden="true"><rect width="1024" height="1024" fill="#1a1d10"/><path class="ring" pathLength="1" d="M649 253.5A293 293 0 1 0 796 440" fill="none" stroke="#fff" stroke-width="30" stroke-linecap="round"/><path class="v" d="M222 314h130l236 430H457z" fill="#A5C715"/><path class="v" d="M580 529h129L592 744H461z" fill="#fff"/><path class="v" d="M696 314h129L709 529H580z" fill="#A5C715"/><circle class="dot" cx="649.5" cy="253" r="29" fill="#A5C715"/></svg>';
const pair = `<div class="pair" role="img" aria-label="Vesopa Go and Alexa">${GO_ICON}<i></i><span><img src="/play-assets/alexa-logo.png" alt="" width="62" height="62"></span></div>`;
const page = (title, body, { narrow = false, ...more } = {}) => shell(title, narrow ? `<div class="ask">${body}</div>` : body, { head: narrow ? `${STYLE}<style>:root{--side:max(20px,calc((100vw - 440px)/2))}main,footer{max-width:480px}</style>` : STYLE, ...more });

const STEPS = `<ol><li>In the Alexa app, open <b>More</b>, then <b>Skills &amp; Games</b>, then <b>Your Skills</b>.</li>
<li>Choose <b>Vesopa Play</b> and enable it.</li><li>Sign in with Vesopa, choose the venue and tap <b>Allow</b>.</li></ol>`;

/** In the Alexa app's sign-in sheet: which venue, and Allow. */
function consentPage({ user, sites }, trip) {
  const venue = sites.length === 1
    ? `<input type="hidden" name="office" value="${esc(sites[0].id)}"><p class="who">${esc(sites[0].name)}</p>`
    : `<label for="office">Venue</label><select id="office" name="office">${sites.map((s) => `<option value="${esc(s.id)}"${s.home ? ' selected' : ''}>${esc(s.name)}</option>`).join('')}</select>`;
  return page('Connect Alexa to Vesopa', `${pair}<h1>Connect Alexa to your venue</h1>
<form method="post" action="/alexa/link/allow"><input type="hidden" name="trip" value="${esc(trip)}">${venue}
<label id="can">Every Echo on your Amazon account can then</label>
<ul class="can" aria-labelledby="can"><li>${echo('kitchen')}<span>show kitchen orders and mark them ready</span></li><li>${echo('customer')}<span>show customers which orders are ready</span></li><li>${echo('nowplaying')}<span>play and change the venue's music</span></li></ul>
<button class="btn main" name="answer" value="allow">Allow</button><button class="btn ghost" name="answer" value="cancel">Cancel</button></form>
<p class="muted">Signed in as ${esc(user.email)}. Disconnect at any time: disable Vesopa Play in the Alexa app, or go to play.vesopa.com/alexa.</p>`, { narrow: true });
}

const appSorry = (text) => page('Vesopa Play', `${pair}<h1>Alexa was not connected</h1><p>${esc(text)}</p><p class="muted">Close this page, then start again in the Alexa app.</p>`, { narrow: true });
const siteSorry = (text) => page('Alexa · Vesopa Play', `${pair}<h1>That did not work</h1><p>${esc(text)}</p><p><a class="btn ghost" href="/alexa">Back to Alexa</a></p>`, { narrow: true });

function introPage() {
  return page('Alexa for your venue · Vesopa Play', `<div class="hero"><div>${pair}<h1>Put your venue on an Echo</h1>
<p>Orders in the kitchen, numbers at the counter, music at the bar. Link Alexa once, on Amazon's own page, then choose what each Echo shows.</p>
<p style="margin-top:24px"><a class="btn main" href="/alexa/start">Sign in with Vesopa</a></p><p class="muted">Use the account you sign in to the back office with.</p></div><div class="stage">${ROLES.map((r) => echo(r.role)).join('')}</div></div>
<div class="three">${ROLES.map((r) => `<div>${echo(r.role)}<h2>${r.label}</h2><p>${esc(r.does)}</p></div>`).join('')}</div>`, {
    canonical: '/alexa', art: ART.alexa, description: "Show kitchen orders, a customer's bill or the venue's music on an Amazon Echo Show. Link Alexa once, on Amazon's own page, then choose what each Echo shows.",
  });
}

const when = (d) => (d ? new Date(d).toLocaleString('en-GB', { timeZone: 'Europe/London', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }) : null);
const SAID = {
  connected: 'Alexa is connected. Say "Alexa, open Customer Display" to each Echo. It appears here, and you can change what it shows.',
  role: 'Changed. If that Echo is off, say "Alexa, open Customer Display", "Alexa, open Kitchen Display" (for order sounds too) or "Alexa, open Display Music" to it.',
  name: 'Name saved.',
  echo: 'Saved.',
  settings: 'Saved. Each Echo changes in a few seconds.',
  unlink: 'Unlinked. That Echo no longer shows this venue.',
  disconnect: 'Disconnected. Those Echos no longer show this venue.',
};

/** play.vesopa.com/alexa, signed in. */
function managePage({ user, csrf, sites, site, accounts, echos, older = [], canConnect, done, settings = { look: 'vesopa', motion: true, adverts: true, sounds: true, locked: false }, venueLook = {} }) {
  const look = settings.look === 'venue' ? venueLook : {};
  const form = (act, id, inner, cls = '') => `<form method="post" action="/alexa/do"${cls ? ` class="${cls}"` : ''}><input type="hidden" name="csrf" value="${esc(csrf)}"><input type="hidden" name="site" value="${esc(site.id)}"><input type="hidden" name="id" value="${esc(id)}"><input type="hidden" name="act" value="${act}">${inner}</form>`;
  const said = Object.hasOwn(SAID, String(done)) ? SAID[done] : '';
  const app = `<details><summary>Use the Alexa app instead</summary>${STEPS}</details>`;
  const connect = accounts.length || echos.length
    ? ''
    : `<div class="panel start"><div><h2>Link Alexa, on Amazon's own page</h2>${canConnect
      ? `<p>Amazon asks you to agree. Every Echo on that account can then show ${esc(site.name)}.</p>${form('connect', '', '<button class="btn main">Connect Alexa</button>')}${app}`
      : `<p>Use the Alexa app on your phone. Every Echo on that Amazon account can then show ${esc(site.name)}.</p>${STEPS}`}</div>${echo('customer')}</div>`;

  const units = echos.map((d) => {
    const seen = when(d.last_seen);
    // One Echo is a row for each name (alexa_echos.js), and Amazon never says
    // which are the same one: the owner can put it right.
    const names = d.names || [];
    const joins = echos.filter((x) => x !== d && x.kind === d.kind && !(x.names || []).some((n) => names.some((m) => m.skill === n.skill)));
    const which = names.length > 1 ? names.map((n) => form('echo', n.id, `<input type="hidden" name="echo" value="own"><button class="btn ghost" style="width:100%">${esc(n.name)} is on another Echo</button>`)).join('') : '';
    const same = names.length === 1 ? joins.map((x) => form('echo', names[0].id, `<input type="hidden" name="echo" value="${esc(x.echo)}"><button class="btn ghost" style="width:100%">Same Echo as ${esc(x.name)}</button>`)).join('') : '';
    return `<div class="unit">${d.screen === false ? speaker(d.role, look) : echo(d.role, look)}<h3>${esc(d.name)}</h3><p class="muted">${seen ? `Last used ${esc(seen)}` : 'Not used yet'}</p>${names.length ? `<p class="muted">Linked as ${esc(names.map((n) => n.name).join(', '))}</p>` : ''}
${form('role', d.id, `<div class="pick" role="group" aria-label="What ${esc(d.name)} does"${d.screen === false ? ' style="grid-template-columns:1fr 1fr"' : ''}>${choicesFor(d).map((r) => `<button name="role" value="${r.role}" aria-pressed="${r.role === d.role}">${r.short}</button>`).join('')}</div>`)}
<details><summary>Rename or unlink</summary><div class="more">${form('name', d.id, `<input class="text" name="name" maxlength="60" value="${esc(d.named ? d.name : '')}" placeholder="Bar, Pass, Counter" aria-label="Name for this Echo"><button class="btn ghost">Save</button>`, 'row')}${which}${same}${form('unlink', d.id, '<button class="btn ghost" style="width:100%">Unlink this Echo</button>')}</div></details></div>`;
  }).join('');

  const people = accounts.map((a) => `<div class="acct"><div class="t"><b>${esc(a.linked_by || 'Amazon account')}</b><span class="muted">Connected ${esc(when(a.linked_at) || '')}</span></div>
<details><summary>Disconnect</summary><p>Every Echo on this Amazon account stops showing ${esc(site.name)}.</p>${form('disconnect', a.id, '<button class="btn ghost">Disconnect account</button>')}</details></div>`).join('');

  return page(`Alexa at ${site.name} · Vesopa Play`, `<div class="top"><h1>Alexa at ${esc(site.name)}</h1>
${sites.length > 1 ? `<form class="venue" method="get" action="/alexa"><div><label for="site">Venue</label><select id="site" name="site">${sites.map((x) => `<option value="${esc(x.id)}"${x === site ? ' selected' : ''}>${esc(x.name)}</option>`).join('')}</select></div><button class="btn ghost">Show</button></form>` : ''}</div>
${said ? `<p class="note" role="status">${esc(said)}</p>` : ''}${connect}
${connect ? '' : `<div class="sec"><h2>Echos</h2><span>${echos.length || 'None yet'}</span></div>
${units ? `<div class="grid">${units}</div>` : `<div class="panel start"><div><h2>Set up your first Echo</h2><p>Say <b>"Alexa, open Customer Display"</b> to it. It appears here, and you can change what it shows.</p></div>${echo('customer')}</div>`}
<p class="muted">Say "Alexa, open Customer Display", "Alexa, open Kitchen Display" or "Alexa, open Display Music" to any Echo. Each name is linked to an Echo once. Kitchen Display and Display Music ask for a six-digit code from Vesopa Go.</p>
${older.length ? `<details><summary>Older Echos</summary><p>These are probably the same Echos from before Alexa was connected again. One that is used comes back to the list.</p>${older.map((d) => `<div class="acct"><div class="t"><b>${esc(d.name)}</b><span class="muted">Last used ${esc(when(d.last_seen) || '')}</span></div>${form('unlink', d.id, '<button class="btn ghost">Remove</button>')}</div>`).join('')}</details>` : ''}
<div class="sec"><h2>Amazon accounts</h2><span>${accounts.length || 'None'}</span></div>
<div class="panel">${people || '<p style="margin-top:0">These Echos were linked with a code. Connect the Amazon account to add more without one.</p>'}<div style="margin-top:18px">${canConnect ? `${form('connect', '', `<button class="btn ${people ? 'ghost' : 'main'}">${people ? 'Connect another account' : 'Connect Alexa'}</button>`)}${app}` : app.replace('Use the Alexa app instead', 'Connect an account in the Alexa app')}</div></div>`}
<div class="sec"><h2>How the screens look</h2></div>
<div class="panel">${form('settings', '', `<div class="looks" role="radiogroup" aria-label="Look">
<label><input type="radio" name="look" value="vesopa"${settings.look === 'venue' ? '' : ' checked'}>${echo('kitchen')}<b>Vesopa</b><span class="muted">The Vesopa Go icon and lime</span></label>
<label><input type="radio" name="look" value="venue"${settings.look === 'venue' ? ' checked' : ''}>${echo('kitchen', venueLook)}<b>${esc(site.name)}</b><span class="muted">Your logo and colour</span></label></div>
<label class="tick"><input type="checkbox" name="motion" value="1"${settings.motion ? ' checked' : ''}><span><b>Motion</b><span class="muted">New orders slide in and the icon draws itself when the screen opens</span></span></label>
<label class="tick"><input type="checkbox" name="adverts" value="1"${settings.adverts ? ' checked' : ''}><span><b>Adverts</b><span class="muted">Your customer display adverts play on Echos too</span></span></label>
<label class="tick"><input type="checkbox" name="sounds" value="1"${settings.sounds ? ' checked' : ''}><span><b>New order bell</b><span class="muted">A Kitchen Display rings once when an order comes in</span></span></label>
<label class="tick"><input type="checkbox" name="locked" value="1"${settings.locked ? ' checked' : ''}><span><b>Lock the customer display</b><span class="muted">Nobody can change a customer's Echo by speaking to it</span></span></label>
<button class="btn ghost" style="margin-top:10px">Save</button>`)}</div>
<div class="end"><span class="muted">Signed in as ${esc(user.email)}</span>${form('signout', '', '<button class="btn ghost">Sign out</button>')}</div>`);
}

module.exports = { consentPage, appSorry, siteSorry, introPage, managePage, echo };
