/**
 * Vesopa Play: connect the venue's Spotify and Apple Music, choose favourite
 * speakers, switch it off, and steer what is playing (src/play.js on the
 * server, 2026-12-19). Laid out like Accounting (Xero): one card per service,
 * Connect / Disconnect, then the settings.
 *
 * Loaded before app.js, like xero.js: app.js's view map names loadPlay, and
 * it uses app.js's `$`, `api`, `esc`, `toast` and `confirmDialog` only from
 * inside a call.
 *
 * Attribution (Spotify and Apple Music design guidelines): the services'
 * own logo files from /play-assets, artwork never cropped or covered, and
 * every song, album and playlist shown links back to the service.
 */

/* global $, api, esc, toast, confirmDialog, may, MusicKit */

let playState = null;
let playTimer = null;
const MUSICKIT_SRC = 'https://js-cdn.music.apple.com/musickit/v3/musickit.js';

const playSay = (t, kind) => { const el = $('play-msg'); if (el) { el.textContent = t || ''; el.className = `small ${kind === 'error' ? 'error' : 'muted'}`; } };
const playLogo = (file, alt, h = 26) => `<img src="/play-assets/${file}" alt="${alt}" style="height:${h}px;vertical-align:middle" onerror="this.replaceWith(document.createTextNode('${alt}'))">`;

async function loadPlay() {
  clearInterval(playTimer);
  const params = new URLSearchParams(location.search);
  if (params.get('play')) {
    toast(params.get('play') === 'connected' ? 'Spotify connected' : 'Spotify was not connected', params.get('play') === 'connected' ? undefined : 'error');
    params.delete('play');
    history.replaceState(null, '', location.pathname + (params.toString() ? `?${params}` : ''));
  }
  try {
    playState = await api('/play/status');
  } catch (e) {
    $('play-body').innerHTML = `<div class="card rd-card"><p class="error">${esc(e.message)}</p></div>`;
    return;
  }
  playRender();
}

// "Connect with Spotify": Spotify's guidelines give no sign-in button, so it is
// the official full logo in green on black (green only on black or white),
// unaltered, after plain words: no other brand on it.
const playSpotifyButton = (words) => `<button type="button" data-play-connect="spotify" aria-label="${words} Spotify"
  style="display:inline-flex;align-items:center;gap:10px;background:#000;color:#fff;border:1px solid #2a2a2a;border-radius:999px;padding:10px 20px;font:600 15px system-ui,sans-serif;cursor:pointer">
  <span>${words}</span><img src="/play-assets/spotify-logo-green.svg" alt="Spotify" style="height:26px"></button>`;

function playProviderCard(key, s, admin) {
  const p = s[key];
  const isSp = key === 'spotify';
  const name = isSp ? 'Spotify' : 'Apple Music';
  // Apple Music: the name in words, never a home-made mark (Apple's identity
  // guidelines); Apple's own badge goes in /play-assets when it is supplied.
  const logo = isSp ? playLogo('spotify-logo-black.svg', 'Spotify', 28) : '<span style="display:inline-flex;align-items:center;gap:10px;font-weight:700;font-size:20px"><img src="/play-assets/apple-music-icon.svg" alt="" style="height:30px;border-radius:7px">Apple Music</span>';
  if (!s.configured[key]) {
    return `<div class="card rd-card"><h3>${logo}</h3><p class="muted small">${name} is not set up on this server yet. Vesopa support adds its keys.</p></div>`;
  }
  if (!p.connected) {
    return `<div class="card rd-card xero-hero"><h3>${logo}</h3>
      <p class="muted">${isSp
        ? 'Sign in with the venue\'s Spotify Premium account. Then every till and Vesopa Go device can choose the music and send it to any speaker: a Spotify Connect speaker, a till, or a phone.'
        : 'Connect the venue\'s Apple Music subscription. Apple Music plays on the device where it is connected: the till, an iPad, or the Vesopa Play player page. On an iPhone or iPad, use AirPlay from Control Centre to send it to speakers.'}</p>
      ${p.refused && p.account ? `<p>Spotify account: <b>${esc(p.account)}</b></p>` : ''}
      ${p.status === 'expired' || p.refused ? `<p class="error small">${esc(p.last_error || `${name} asked to be connected again.`)}</p>` : ''}
      ${admin ? (isSp ? `${playSpotifyButton(p.refused ? 'Connect a different account on' : 'Connect with')}${p.refused ? ' <button class="btn" data-play-disconnect="spotify">Disconnect</button>' : ''}` : `<button class="btn primary" data-play-connect="${key}">Connect Apple Music</button>`) : `<p class="muted small">An admin connects ${name}.</p>`}</div>`;
  }
  return `<div class="card rd-card">
    <div class="pp-head"><h3 style="margin:0">${logo} <span style="margin-left:8px">Connected${p.account ? ` to ${esc(p.account)}` : ''}</span></h3>
      ${admin ? `<button class="btn" data-play-disconnect="${key}">Disconnect</button>` : ''}</div>
    ${isSp && p.premium === false ? '<p class="error small">This Spotify account is not Premium. Spotify only lets Premium accounts be controlled from other apps.</p>' : ''}
    ${p.reconnect_soon ? '<p class="error small">Spotify asks for a new sign-in every 180 days. Connect again soon so the music does not stop.</p>' : ''}
    ${p.last_error ? `<p class="error small">Last problem: ${esc(p.last_error)}</p>` : ''}
    <p class="muted small">Connected${p.connected_by ? ` by ${esc(p.connected_by)}` : ''}${p.connected_at ? ` on ${esc(new Date(p.connected_at).toLocaleDateString('en-GB'))}` : ''}.</p>
    ${admin && isSp ? playSpotifyButton('Connect a different account on') : ''}</div>`;
}

function playRender() {
  const s = playState;
  const admin = typeof may !== 'function' || may('play.music.connect');
  const body = $('play-body');
  body.innerHTML = `
    <div class="card rd-card">
      <div class="pp-head"><h3 style="margin:0">Vesopa Play for this venue</h3>
        <label class="check"><input type="checkbox" id="play-enabled" ${s.enabled ? 'checked' : ''} ${admin ? '' : 'disabled'}> On</label></div>
      <p class="muted small">When it is off, the music keys disappear from the tills and Vesopa Go and nothing can be played from Vesopa.</p>
      ${admin ? `<div class="pp-head"><span class="muted small">Connect from a phone instead: make a code, then open play.vesopa.com on the phone.</span>
        <button class="btn" id="play-link">Make a code</button></div><div id="play-link-box"></div>` : ''}
      <span id="play-msg" class="small"></span>
    </div>
    ${playProviderCard('spotify', s, admin)}
    ${playProviderCard('apple', s, admin)}
    <div class="card rd-card" id="play-alexa"><h3>Alexa</h3><p class="muted small">Loading…</p></div>
    ${s.spotify.connected ? `<div class="card rd-card" id="play-now"><h3>Now playing</h3><p class="muted small">Loading…</p></div>
      <div class="card rd-card"><div class="pp-head"><h3 style="margin:0">Speakers</h3><button class="btn" id="play-devices-refresh">Refresh</button></div>
        <p class="muted small">Every Spotify Connect speaker the account can see right now. Star the venue's own speakers so they come first on the tills and Vesopa Go. A speaker only shows here while it is switched on.</p>
        <div id="play-devices"><p class="muted small">Loading…</p></div></div>` : ''}
    ${admin ? `<div class="card rd-card"><h3>Spotify Soloist (the till as a speaker)</h3>
      <p class="muted small">A Windows till can play Spotify itself through its own speakers or sound system. Each venue makes its own Spotify Soloist key at developer.spotify.com/dashboard/soloist (the Spotify account must be Premium) and pastes it here. The till fetches Spotify Soloist from Spotify when "Use this till as a speaker" is switched on.</p>
      <label class="field"><span>Spotify Soloist key ${s.soloist_key_set ? '(saved)' : ''}</span><input type="password" id="play-soloist" placeholder="${s.soloist_key_set ? 'Saved: type a new one to replace it' : 'Paste the key'}" autocomplete="off"></label>
      <button class="btn" id="play-soloist-save">Save key</button> ${s.soloist_key_set ? '<button class="btn" id="play-soloist-clear">Remove key</button>' : ''}</div>` : ''}`;

  body.querySelectorAll('[data-play-connect]').forEach((b) => { b.onclick = () => (b.dataset.playConnect === 'spotify' ? playConnectSpotify() : playConnectApple()); });
  body.querySelectorAll('[data-play-disconnect]').forEach((b) => { b.onclick = () => playDisconnect(b.dataset.playDisconnect); });
  if ($('play-enabled')) $('play-enabled').onchange = (e) => playSave({ enabled: e.target.checked });
  if ($('play-link')) $('play-link').onclick = playMakeLink;
  if ($('play-soloist-save')) $('play-soloist-save').onclick = () => { const v = $('play-soloist').value.trim(); if (v) playSave({ soloist_key: v }); };
  if ($('play-soloist-clear')) $('play-soloist-clear').onclick = () => playSave({ soloist_key: '' });
  playLoadAlexa();
  if (s.spotify.connected) {
    $('play-devices-refresh').onclick = playLoadDevices;
    playLoadNow();
    playLoadDevices();
    playTimer = setInterval(() => { if (document.getElementById('play-now')) playLoadNow(); else clearInterval(playTimer); }, 8000);
  }
}

/*
 * Alexa: the same settings as Vesopa Go and play.vesopa.com/alexa
 * (src/play_alexa.js). Connecting happens on play.vesopa.com, where Amazon
 * asks the person; everything after it is here too.
 */
const PLAY_ALEXA_SCREENS = [['kitchen', 'Kitchen display'], ['customer', 'Customer display'], ['nowplaying', 'Now playing']];
const PLAY_ALEXA_SPEAKER = [['nowplaying', 'Music'], ['sounds', 'Order sounds']];
const playSeen = (d) => (d ? new Date(d).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }) : '');

async function playLoadAlexa(said = '') {
  const box = $('play-alexa');
  if (!box) return;
  const admin = typeof may !== 'function' || may('play.music.connect');
  let a;
  try { a = await api('/play/alexa'); } catch (e) { box.innerHTML = `<h3>Alexa</h3><p class="error small">${esc(e.message)}</p>`; return; }
  if (!a.configured) { box.hidden = true; return; }
  const on = a.accounts.length || a.devices.length;
  const off = admin ? '' : 'disabled';
  const look = a.settings.look;
  const swatch = (c) => `<i style="display:inline-block;width:14px;height:14px;border-radius:4px;vertical-align:-2px;background:${esc(c)}"></i>`;
  box.innerHTML = `
    <div style="display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap"><h3 style="margin:0;display:flex;align-items:center">
        <img src="/play-assets/brand/go-icon.svg" alt="Vesopa Go" style="width:44px;height:44px;border-radius:10px">
        <i style="width:22px;height:2px;background:#A5C715"></i>
        <img src="/play-assets/alexa-logo.png" alt="Alexa" style="width:44px;height:44px;border-radius:10px;border:1px solid #ddd;background:#fff;object-fit:contain">
        <span style="margin-left:14px">Alexa</span></h3>
      ${admin ? `<a class="btn${on ? '' : ' primary'}" href="https://play.vesopa.com/alexa" target="_blank" rel="noopener">${on ? 'Connect another account' : 'Connect Alexa'}</a>` : ''}</div>
    <p class="muted small">${on ? 'Choose what each Echo shows and how its screen looks. Say "Alexa, open Customer Display" to an Echo and it is listed here. Then say "kitchen display" or "display music", or touch the screen.' : 'Show kitchen orders, a collection screen or the music on an Amazon Echo Show, by voice, and change songs by touch.'}</p>
    ${a.accounts.map((x) => `<div style="display:flex;align-items:center;justify-content:space-between;gap:12px;flex-wrap:wrap;padding:6px 0"><span>Amazon account connected by ${esc(x.linked_by)} <span class="muted small">${esc(playSeen(x.linked_at))}</span></span>
      ${admin ? `<button class="btn" data-alexa-account="${esc(x.id)}">Disconnect</button>` : ''}</div>`).join('')}
    ${a.devices.length ? `<table><thead><tr><th>Echo</th><th>Shows</th><th>Last used</th><th></th></tr></thead><tbody>${a.devices.map((d, i) => `<tr>
      <td><input data-alexa-name="${esc(d.id)}" value="${esc(d.name)}" maxlength="60" aria-label="Name" ${off}>${((a.echos[i] || {}).names || []).length > 1 ? `<div class="muted small">${esc(a.echos[i].names.map((n) => n.name).join(', '))}</div>` : ''}</td>
      <td><select data-alexa-role="${esc(d.id)}" aria-label="Shows" ${off}>${d.role ? '' : '<option value="" selected disabled>Choose a screen</option>'}${(d.screen === false ? PLAY_ALEXA_SPEAKER : PLAY_ALEXA_SCREENS).map(([v, t]) => `<option value="${v}" ${v === d.role ? 'selected' : ''}>${t}</option>`).join('')}</select></td>
      <td class="muted small">${esc(playSeen(d.last_seen))}</td>
      <td>${admin ? `<button class="btn" data-alexa-unlink="${esc(d.id)}">Unlink</button>` : ''}</td></tr>`).join('')}</tbody></table>` : ''}
    ${a.older_echos.length ? `<details><summary class="small">Older Echos</summary><p class="muted small">These are probably the same Echos from before Alexa was connected again. One that is used comes back to the list.</p>${a.older_echos.map((d) => `<div style="display:flex;align-items:center;justify-content:space-between;gap:12px;padding:6px 0"><span>${esc(d.name)} <span class="muted small">${esc(playSeen(d.last_seen))}</span></span>${admin ? `<button class="btn" data-alexa-unlink="${esc(d.id)}">Unlink</button>` : ''}</div>`).join('')}</details>` : ''}
    <h4 style="margin:18px 0 6px">How the screens look</h4>
    <label class="check"><input type="radio" name="play-alexa-look" value="vesopa" ${look === 'venue' ? '' : 'checked'} ${off}> Vesopa: the Vesopa Go icon and lime</label>
    <label class="check"><input type="radio" name="play-alexa-look" value="venue" ${look === 'venue' ? 'checked' : ''} ${off}> This venue: your own logo and colour ${swatch(a.venue_look.accent)}</label>
    <label class="check"><input type="checkbox" id="play-alexa-motion" ${a.settings.motion ? 'checked' : ''} ${off}> Motion: new orders slide in and the icon draws itself</label>
    <label class="check"><input type="checkbox" id="play-alexa-adverts" ${a.settings.adverts ? 'checked' : ''} ${off}> Adverts: your customer display adverts play on Echos too</label>
    <label class="check"><input type="checkbox" id="play-alexa-sounds" ${a.settings.sounds ? 'checked' : ''} ${off}> New order bell: a kitchen display rings once when an order comes in</label>
    <label class="check"><input type="checkbox" id="play-alexa-locked" ${a.settings.locked ? 'checked' : ''} ${off}> Lock the customer display: nobody can change it by speaking to it</label>
    <span class="small muted" role="status">${esc(said)}</span>`;
  const send = async (path, body, done) => {
    try { await api(`/play/alexa/${path}`, { method: 'POST', body: JSON.stringify(body || {}) }); playLoadAlexa(done || 'Saved. Each Echo changes in a few seconds.'); }
    catch (e) { toast(e.message, 'error'); playLoadAlexa(); }
  };
  box.querySelectorAll('[data-alexa-role]').forEach((x) => { x.onchange = () => send(`devices/${x.dataset.alexaRole}`, { role: x.value }); });
  box.querySelectorAll('[data-alexa-name]').forEach((x) => { x.onchange = () => (x.value.trim() ? send(`devices/${x.dataset.alexaName}`, { name: x.value }, 'Name saved.') : playLoadAlexa()); });
  box.querySelectorAll('[data-alexa-unlink]').forEach((x) => { x.onclick = async () => { if (await confirmDialog('Unlink this Echo? It stops showing this venue straight away.', { confirmLabel: 'Unlink' })) send(`devices/${x.dataset.alexaUnlink}/unlink`, null, 'Echo unlinked.'); }; });
  box.querySelectorAll('[data-alexa-account]').forEach((x) => { x.onclick = async () => { if (await confirmDialog('Disconnect this Amazon account? Its Echos stop showing this venue straight away.', { confirmLabel: 'Disconnect' })) send(`accounts/${x.dataset.alexaAccount}/disconnect`, null, 'Disconnected.'); }; });
  box.querySelectorAll('[name="play-alexa-look"]').forEach((x) => { x.onchange = () => send('settings', { look: x.value }); });
  $('play-alexa-motion').onchange = (e) => send('settings', { motion: e.target.checked });
  $('play-alexa-sounds').onchange = (e) => send('settings', { sounds: e.target.checked });
  $('play-alexa-locked').onchange = (e) => send('settings', { locked: e.target.checked });
  $('play-alexa-adverts').onchange = (e) => send('settings', { adverts: e.target.checked });
}

async function playSave(patch) {
  try { playState = await api('/play/settings', { method: 'PUT', body: JSON.stringify(patch) }); playRender(); toast('Saved'); }
  catch (e) { toast(e.message, 'error'); }
}

async function playMakeLink() {
  try {
    const r = await api('/play/link', { method: 'POST', body: '{}' });
    $('play-link-box').innerHTML = `<p>Code <b style="font-size:22px;letter-spacing:.15em">${esc(r.code)}</b> for 15 minutes.<br>
      <a href="${esc(r.url)}" target="_blank" rel="noopener">${esc(r.url)}</a></p>`;
  } catch (e) { playSay(e.message, 'error'); }
}

async function playConnectSpotify() {
  playSay('Opening Spotify…');
  let win = null;
  try { win = window.open('', 'vesopa-play'); } catch { win = null; }
  try {
    const r = await api('/play/spotify/connect', { method: 'POST', body: JSON.stringify({ via: 'backoffice', return_to: location.pathname }) });
    if (win && !win.closed) { win.location.href = r.url; playSay('Sign in to Spotify in the new window. This page updates by itself when you are done.'); }
    else location.href = r.url;
  } catch (e) {
    if (win && !win.closed) win.close();
    playSay(e.message, 'error');
  }
}

function playLoadMusicKit() {
  if (window.MusicKit) return Promise.resolve();
  return new Promise((resolve, reject) => {
    const s = document.createElement('script');
    s.src = MUSICKIT_SRC; s.async = true; s.setAttribute('data-web-components', '');
    document.addEventListener('musickitloaded', () => resolve(), { once: true });
    s.onerror = () => reject(new Error('Apple Music could not be loaded.'));
    document.head.appendChild(s);
    setTimeout(() => (window.MusicKit ? resolve() : null), 4000);
  });
}

async function playConnectApple() {
  playSay('Opening Apple Music…');
  try {
    const d = await api('/play/apple/developer-token');
    await playLoadMusicKit();
    const mk = await MusicKit.configure({ developerToken: d.token, app: { name: d.app_name, build: d.build } });
    const userToken = await mk.authorize();
    playState = await api('/play/apple/token', { method: 'POST', body: JSON.stringify({ music_user_token: userToken }) });
    playRender();
    toast('Apple Music connected');
  } catch (e) {
    playSay((e && e.message) || 'Apple Music sign-in was cancelled.', 'error');
  }
}

async function playDisconnect(provider) {
  const name = provider === 'spotify' ? 'Spotify' : 'Apple Music';
  const yes = typeof confirmDialog === 'function'
    ? await confirmDialog(`Disconnect ${name}? The tills and Vesopa Go stop controlling it until it is connected again.`, { okLabel: 'Disconnect' })
    : window.confirm(`Disconnect ${name}?`);
  if (!yes) return;
  try { playState = await api(`/play/${provider}/disconnect`, { method: 'POST', body: '{}' }); playRender(); }
  catch (e) { toast(e.message, 'error'); }
}

async function playLoadNow() {
  const box = $('play-now');
  if (!box) return;
  let p;
  try { p = await api('/play/spotify/player'); } catch (e) { box.innerHTML = `<h3>Now playing</h3><p class="muted small">${esc(e.message)}</p>`; return; }
  const it = p.item;
  box.innerHTML = `<div class="pp-head"><h3 style="margin:0">Now playing</h3>${playLogo('spotify-logo-black.svg', 'Spotify', 22)}</div>
    ${it ? `<div style="display:flex;gap:14px;align-items:center;margin-top:10px">
      ${it.image ? `<img src="${esc(it.image)}" alt="" style="width:84px;height:84px;border-radius:4px">` : ''}
      <div style="min-width:0;flex:1"><b>${esc(it.name)}</b><br><span class="muted small">${esc((it.artists || []).join(', '))}${it.album ? ` · ${esc(it.album)}` : ''}</span><br>
      <span class="muted small">On ${esc(p.device ? p.device.name : 'no speaker')}</span>
      ${it.link ? `<br><a class="small" href="${esc(it.link)}" target="_blank" rel="noopener">PLAY ON SPOTIFY</a>` : ''}</div></div>`
    : `<p class="muted small">${p.device ? `Nothing playing on ${esc(p.device.name)}.` : 'Nothing playing. Choose a speaker below.'}</p>`}
    <div style="display:flex;gap:8px;margin-top:12px;flex-wrap:wrap">
      <button class="btn" data-pa="previous">Back</button>
      <button class="btn primary" data-pa="${p.playing ? 'pause' : 'play'}">${p.playing ? 'Pause' : 'Play'}</button>
      <button class="btn" data-pa="next">Next</button>
      ${p.device && p.device.supports_volume ? `<input type="range" min="0" max="100" value="${Number(p.device.volume) || 0}" id="play-vol" style="flex:1;min-width:140px">` : ''}
    </div>`;
  box.querySelectorAll('[data-pa]').forEach((b) => { b.onclick = () => playAction(b.dataset.pa); });
  if ($('play-vol')) $('play-vol').onchange = (e) => playAction('volume', { volume: Number(e.target.value) });
}

async function playAction(action, body = {}) {
  try { await api(`/play/spotify/${action}`, { method: 'PUT', body: JSON.stringify(body) }); setTimeout(playLoadNow, 500); }
  catch (e) { toast(e.message, 'error'); }
}

async function playLoadDevices() {
  const box = $('play-devices');
  if (!box) return;
  let d;
  try { d = await api('/play/spotify/devices'); } catch (e) { box.innerHTML = `<p class="muted small">${esc(e.message)}</p>`; return; }
  const admin = typeof may !== 'function' || may('play.music.connect');
  if (!d.devices.length) { box.innerHTML = '<p class="muted small">No speakers are on. Open Spotify on a speaker, phone or till and it appears here.</p>'; return; }
  box.innerHTML = `<table><thead><tr><th></th><th>Speaker</th><th>Type</th><th>Volume</th><th></th></tr></thead><tbody>${d.devices.map((x) => `<tr>
    <td>${admin ? `<button class="btn" data-fav="${esc(x.id)}" data-name="${esc(x.name)}" title="Favourite">${x.favourite ? '★' : '☆'}</button>` : (x.favourite ? '★' : '')}</td>
    <td>${esc(x.name)}${x.active ? ' <span class="muted small">(playing)</span>' : ''}</td><td>${esc(x.type)}</td><td>${x.volume == null ? '' : `${x.volume}%`}</td>
    <td>${x.active || x.restricted ? '' : `<button class="btn" data-play-here="${esc(x.id)}">Play here</button>`}</td></tr>`).join('')}</tbody></table>`;
  box.querySelectorAll('[data-play-here]').forEach((b) => { b.onclick = async () => { await playAction('transfer', { device_id: b.dataset.playHere }); playLoadDevices(); }; });
  box.querySelectorAll('[data-fav]').forEach((b) => {
    b.onclick = async () => {
      const favs = (playState.favourites || []).filter((f) => f.id !== b.dataset.fav);
      if (b.textContent === '☆') favs.push({ id: b.dataset.fav, name: b.dataset.name, type: 'spotify' });
      try { playState = await api('/play/settings', { method: 'PUT', body: JSON.stringify({ favourites: favs }) }); playLoadDevices(); }
      catch (e) { toast(e.message, 'error'); }
    };
  });
}

window.addEventListener('message', (e) => {
  if (e.origin !== location.origin || !e.data || e.data.type !== 'vesopa:play') return;
  playSay(e.data.ok ? 'Connected.' : 'Not connected.', e.data.ok ? '' : 'error');
  if (document.getElementById('play-body')) loadPlay();
});
