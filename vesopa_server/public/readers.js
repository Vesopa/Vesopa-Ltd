/**
 * Devices › Vesopa Readers (owner, 2026-12-07: "make this available to the
 * back office while a reader is connected ... once connected show the live
 * logs"). The venue's Vesopa Readers (ESP32 + PN532, src/vesopa_reader.js):
 * whether each is online, its live log, a test read or a TEST payment, and a
 * pairing code to join a new one to this venue over USB.
 *
 * Payments here are tests: no money moves. Loaded before app.js like the
 * other page scripts; uses its `$`, `api`, `esc` and `toast` only from inside
 * a call.
 */

/* global $, api, esc, toast */

const readerPage = { rows: [], open: null, seq: 0, timer: null, lines: [], job: null, code: null };

const READER_SCHEMES = { visa: 'Visa', mastercard: 'Mastercard', maestro: 'Maestro', amex: 'American Express', discover: 'Discover', jcb: 'JCB', unionpay: 'UnionPay', diners: 'Diners Club' };

/** Membership cards the server names by itself (src/vesopa_reader.js). */
const READER_OWN = { vas: 'in Apple Wallet', gst: 'in Google Wallet', tag: 'on an NFC card' };

/** What a reader's answer means, in words. */
function readerResultText(job) {
  const res = (job && job.result) || {};
  const c = res.card || {};
  const amount = job && job.kind === 'pay' && job.amount_minor ? ' £' + (job.amount_minor / 100).toFixed(2) : '';
  switch (res.status) {
    case 'approved':
      return 'Training payment' + amount + ' approved (no money taken): ' + (READER_SCHEMES[c.scheme] || c.label || 'card')
        + (c.last4 ? ' •••• ' + c.last4 : '') + (c.expiry ? ', expires ' + c.expiry : '') + (c.wallet ? ', Apple Pay / Google Pay' : '');
    case 'read':
      if (job && job.kind === 'check') return readerCheckText(job);
      if (job && job.kind === 'identify') return readerIdentifyText(res);
      if (READER_OWN[(res.credential || {}).type]) return res.message || 'Membership card ' + READER_OWN[res.credential.type];
      return c.phone
        ? 'A phone or watch (its ID ' + (c.uid || '') + ' changes every tap, so it is not a card number). Use Training payment for Apple Pay or Google Pay.'
        : 'Card or tag ' + (c.uid || '?');
    case 'written': return res.message || 'Card written';
    case 'declined': return 'Not approved' + (res.message ? ': ' + res.message : '');
    case 'cancelled': return 'Cancelled';
    case 'timeout': return 'No card was tapped in time';
    default: return (res.message || 'Something went wrong') + '';
  }
}

/** A card check (src/reader_card_check.js): what is on the card, and its test account at Open Banking's test bank. */
function readerCheckText(job) {
  const c = job.result.card || {};
  const k = job.result.check || {};
  const sum = '£' + ((job.amount_minor || 0) / 100).toFixed(2);
  const money = (b) => (b.amount.startsWith('-') ? '-' : '') + (b.currency === 'GBP' ? '£' : b.currency + ' ') + b.amount.replace('-', '');
  const card = (READER_SCHEMES[c.scheme] || c.label || 'Card') + (c.last4 ? ' •••• ' + c.last4 : '') + (c.wallet ? ' on a phone or watch' : '')
    + (c.expiry ? ', expires ' + c.expiry + (k.in_date === true ? ' (in date)' : k.in_date === false ? ' (OUT OF DATE)' : '') : '') + '. ';
  switch (k.state) {
    case 'pending': return card + 'Asking the test bank…';
    case 'linked': return card + 'Test balance ' + money(k.balance) + (k.account ? ' (test account ending ' + k.account + ')' : '') + '. Enough for ' + sum + ': '
      + (k.enough === true ? 'yes' : k.enough === false ? 'NO' : 'the test bank did not say');
    case 'not_linked': return card + 'Not linked to a test account yet, so there is no balance to show';
    case 'ended': return card + 'Its test account needs linking again';
    case 'unknown': return card + 'It did not say enough to be linked to a test account';
    default: return card + (k.message || 'The test bank did not answer. Tap again.');
  }
}
/** Link or Unlink, beside a checked card. */
function readerCheckHtml(readerId, job) {
  const k = job && job.kind === 'check' && job.result && job.result.check;
  if (!k || !['linked', 'not_linked', 'ended'].includes(k.state)) return '';
  return ' <button class="btn btn-small" data-reader-link="' + esc(readerId) + '" data-job="' + esc(job.id) + '"' + (k.state === 'linked' ? ' data-off="1">Unlink' : '>Link to a test account') + '</button>';
}
async function readerLink(readerId, jobId, off) {
  const at = '/backoffice/readers/' + encodeURIComponent(readerId) + '/jobs/' + encodeURIComponent(jobId) + (off ? '/unlink-account' : '/link-account');
  // Opened now, while the click still allows it, and sent on when the address is known.
  const page = off ? null : window.open('about:blank', '_blank');
  try {
    const r = await api(at, { method: 'POST' });
    if (off) { toast('Unlinked. Tap the card again to see.', 'success'); loadReaders().catch(() => {}); return; }
    if (page) { page.opener = null; page.location.replace(r.link); } else window.location.assign(r.link);
    $('readers-result').textContent = 'Finish linking on the page that opened, then check the card again.';
  } catch (e) {
    if (page) page.close();
    toast(e.message, 'error');
  }
}

/** The Stripe sandbox run of an approved test payment (src/reader_stripe_test.js), as HTML. */
function readerStripeHtml(readerId, job) {
  const st = job && job.result && job.result.stripe;
  if (!st) return '';
  if (st.state === 'pending') return ' <span class="pill">Stripe test mode: sending…</span>';
  if (st.state === 'error') return ' <span class="pill bad">Stripe test mode: ' + esc(st.message || 'failed') + '</span>';
  const link = st.dashboard ? ' <a href="' + esc(st.dashboard) + '" target="_blank" rel="noopener">' + esc(st.id) + '</a>' : '';
  const refund = st.state === 'succeeded'
    ? ' <button class="btn small" data-reader-refund="' + esc(readerId) + '" data-job="' + esc(job.id) + '">Refund</button>' : '';
  return ' <span class="pill ' + (st.state === 'succeeded' ? 'on' : '') + '">Stripe test mode: ' + esc(st.state) + '</span>' + link + refund;
}

/** What the open reader's firmware update is doing (src/reader_firmware.js), in words. */
function readerUpdateText(r) {
  const u = r.update || {};
  if (u.state === 'wanted') return u.note ? 'The update did not finish. Trying again soon.' : 'The update starts when the reader is not in use.';
  if (u.state === 'sent') return 'Updating now. It takes about a minute: do not unplug the reader.';
  if (u.available && !u.over_wifi) return 'A new version is ready. This reader needs it once by USB cable; after that it updates over the Wi-Fi.';
  if (u.state === 'failed' && u.available) return 'The last update did not work and the reader kept its old version.' + (u.note ? ' ' + u.note.replace(/[.\s]*$/, '.') : '');
  if (u.available) return 'A new version is ready.';
  return u.latest && r.fw ? 'This reader has the newest version.' : '';
}

function renderReaderUpdate(r) {
  const box = $('readers-update');
  if (!box) return;
  const u = r && r.update;
  box.hidden = !(u && u.latest);
  if (box.hidden) return;
  const busy = u.state === 'wanted' || u.state === 'sent';
  const go = $('readers-update-now');
  go.hidden = !(u.available && u.over_wifi) || busy;
  go.disabled = !r.online;
  $('readers-update-text').textContent = readerUpdateText(r) + (u.available && u.over_wifi && !busy ? ' ' + r.fw + ' → ' + u.latest + (u.notes ? ': ' + u.notes : '') : '');
  $('readers-update-auto').checked = !!u.auto;
}

async function readerUpdateNow() {
  const r = readerPage.rows.find((x) => x.reader_id === readerPage.open);
  if (!r || !window.confirm('Update this reader now? It cannot take cards for about a minute. Keep it plugged in.')) return;
  $('readers-update-now').disabled = true;
  try {
    r.update = (await api('/backoffice/readers/' + encodeURIComponent(r.reader_id) + '/update', { method: 'POST' })).update;
  } catch (e) {
    toast(e.message, 'error');
  }
  renderReaderUpdate(r);
}

async function readerRefund(readerId, jobId) {
  try {
    await api('/backoffice/readers/' + encodeURIComponent(readerId) + '/jobs/' + encodeURIComponent(jobId) + '/refund', { method: 'POST' });
    toast('Refunded in Stripe test mode');
  } catch (e) {
    toast(e.message, 'error');
  }
  loadReaders().catch(() => {});
}

function readerAgo(iso) {
  if (!iso) return 'never';
  const s = Math.max(0, Math.round((Date.now() - new Date(iso).getTime()) / 1000));
  return s < 60 ? s + ' s ago' : s < 3600 ? Math.round(s / 60) + ' min ago' : new Date(iso).toLocaleString('en-GB');
}

async function loadReaders() {
  const box = $('readers-list');
  if (!box) return;
  try {
    readerPage.rows = (await api('/backoffice/readers')).readers || [];
  } catch (e) {
    box.innerHTML = '<p class="muted small">Vesopa Readers are not available on this server yet.</p>';
    return;
  }
  if (!readerPage.open && readerPage.rows.length) readerPage.open = (readerPage.rows.find((r) => r.online) || readerPage.rows[0]).reader_id;
  renderReaders();
  readerWatch();
  loadReaderAudit();
  loadSunKeys();
}

function renderReaders() {
  const box = $('readers-list');
  if (!readerPage.rows.length) {
    box.innerHTML = '<p class="muted small">No reader has joined this venue yet. Get a pairing code below and type it into the reader.</p>';
    $('readers-actions').hidden = true;
    renderReaderUpdate(null);
    $('readers-log-title').textContent = '';
    $('readers-recent').innerHTML = '';
    return;
  }
  box.innerHTML = readerPage.rows.map((r) => '<div class="reader-row' + (r.reader_id === readerPage.open ? ' open' : '') + '" data-reader="' + esc(r.reader_id) + '" style="padding:6px 0;cursor:pointer">'
    + '<b>' + esc(r.name) + '</b> <span class="muted small">' + esc(r.reader_id) + (r.fw ? ' &middot; firmware ' + esc(r.fw) : '')
    + (r.local ? ' &middot; ' + esc(r.local.ip) : '') + ' &middot; heard ' + esc(readerAgo(r.seen_at)) + '</span> '
    + (r.online ? '<span class="pill on">Connected' + (r.live ? ' (live link)' : '') + '</span>' : '<span class="pill bad">Offline</span>')
    + (r.wallet || r.google_wallet ? ' <span class="pill">Reads ' + (r.wallet && r.google_wallet ? 'Apple and Google' : r.wallet ? 'Apple' : 'Google') + ' Wallet cards</span>' : '')
    + ((r.waiting || []).length ? ' <span class="pill">Waiting for a card</span>' : '')
    + '</div>').join('');
  const r = readerPage.rows.find((x) => x.reader_id === readerPage.open);
  $('readers-actions').hidden = !r;
  $('readers-check').hidden = !(r && r.card_check);
  $('readers-cancel').hidden = !(r && (r.waiting || []).length);
  $('readers-log-title').textContent = r ? 'Live log: ' + r.name + (r.online ? '' : ' (offline: the last lines it sent)') : '';
  // Role and buzzer (phase 4): an always-on reader listens for taps on its own.
  $('readers-setup').hidden = !r;
  if (r) {
    $('readers-role').value = r.role || 'till';
    $('readers-buzzer').value = r.buzzer == null ? '' : String(r.buzzer);
    const fw = String(r.fw || '0').split('.').map(Number);
    const knowsRoles = fw[0] > 0 || fw[1] >= 8;
    $('readers-setup-note').textContent = knowsRoles ? '' : 'Roles and the buzzer need firmware 0.8.0 or newer.';
  }
  renderReaderUpdate(r);
  const taps = (r && r.taps) || [];
  const TAP_ROLE = { checkin: 'Check-in', clock: 'Staff clock', kiosk: 'Kiosk', till: 'Till' };
  const TAP_OUT = { ok: 'OK', refused: 'Refused', unknown: 'Not known' };
  const tapsHtml = taps.length
    ? '<h4 style="margin:12px 0 6px">Recent taps</h4><table class="table small"><tbody>' + taps.map((t) => '<tr><td class="muted">'
      + esc(new Date(t.at).toLocaleTimeString('en-GB')) + (t.queued ? ' (kept offline)' : '') + '</td><td>' + esc(TAP_ROLE[t.role] || t.role) + '</td><td>'
      + esc(TAP_OUT[t.outcome] || t.outcome) + '</td><td>' + esc(t.message || '') + '</td></tr>').join('') + '</tbody></table>'
    : '';
  const recent = (r && r.recent) || [];
  $('readers-recent').innerHTML = recent.length
    ? '<h4 style="margin:12px 0 6px">Recent results</h4><table class="table small"><tbody>' + recent.map((h) => '<tr><td class="muted">'
      + esc(new Date(h.at).toLocaleTimeString('en-GB')) + '</td><td>' + esc(h.kind === 'pay' ? 'Training payment' : h.kind === 'check' ? 'Card check' : h.kind === 'identify' ? 'Identify' : h.kind === 'write' ? 'Write' : 'Read') + '</td><td>'
      + esc(readerResultText(h)) + readerStripeHtml(r.reader_id, h) + readerCheckHtml(r.reader_id, h) + '</td></tr>').join('') + '</tbody></table>' + tapsHtml
    : tapsHtml;
  // A pairing code that has been used (a new reader appeared) or has run out is taken off the page.
  if (readerPage.code && (Date.now() > readerPage.code.until || readerPage.rows.length > readerPage.code.count)) {
    readerPage.code = null;
    $('readers-code-out').innerHTML = readerPage.rows.length ? 'The reader joined this venue.' : '';
  }
}

function renderReaderLog() {
  const pre = $('readers-log');
  const atEnd = pre.scrollTop + pre.clientHeight >= pre.scrollHeight - 8;
  pre.textContent = readerPage.lines.map((l) => new Date(l.at).toLocaleTimeString('en-GB') + '  ' + l.line).join('\n') || 'Nothing yet. The reader sends its log every few seconds while it is connected.';
  if (atEnd) pre.scrollTop = pre.scrollHeight;
}

async function readerPollLog() {
  const id = readerPage.open;
  if (!id) return;
  try {
    const r = await api('/backoffice/readers/' + encodeURIComponent(id) + '/logs?after=' + readerPage.seq);
    if (id !== readerPage.open) return;
    if (r.seq < readerPage.seq) readerPage.lines = [];  // the server started again
    readerPage.lines = readerPage.lines.concat(r.logs || []).slice(-400);
    readerPage.seq = r.seq;
    renderReaderLog();
  } catch (e) {
    // shown on the next good poll
  }
}

/** While Devices is open: the log every 2 seconds, the list every 10. */
function readerWatch() {
  if (readerPage.timer) return;
  let n = 0;
  readerPage.timer = setInterval(() => {
    const view = $('view-devices');
    if (!view || view.hidden) {
      clearInterval(readerPage.timer);
      readerPage.timer = null;
      return;
    }
    readerPollLog();
    if (++n % 2 === 0) loadReaders().catch(() => {});
  }, 2000);
  readerPollLog();
}

async function readerRun(kind) {
  const id = readerPage.open;
  if (!id || readerPage.job) return;
  let amount = 0;
  if (kind === 'pay' || kind === 'check') {
    const v = Number(String(window.prompt(kind === 'pay' ? 'Training payment amount in £ (no money is taken)' : 'Is there enough for how much, in £? (a test: no money is taken)', kind === 'pay' ? '1.00' : '10.00') || '').replace(/[£\s]/g, ''));
    if (!(v > 0 && v <= 10000)) return;
    amount = Math.round(v * 100);
  }
  const job = 'bo-' + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
  const out = $('readers-result');
  // Known before it is asked for, so Cancel works from the first moment.
  const mine = readerPage.job = { reader: id, id: job, cancelled: false };
  $('readers-cancel').hidden = false;
  out.textContent = 'Asking the reader…';
  try {
    await api('/backoffice/readers/' + encodeURIComponent(id) + '/jobs', { method: 'POST', body: JSON.stringify({ id: job, kind, amount_minor: amount }) });
  } catch (e) {
    readerPage.job = null;
    $('readers-cancel').hidden = true;
    out.textContent = e.message;
    return;
  }
  if (mine.cancelled) { readerPage.job = null; readerLetGo(id, job); return; }
  out.textContent = kind === 'check'
    ? 'Card check: hold a card, or an unlocked Apple Pay or Google Pay, on the reader…'
    : kind === 'pay'
    ? 'Training payment £' + (amount / 100).toFixed(2) + ': unlock Apple Pay or Google Pay (or take a card) and hold it on the reader…'
    : 'Tap a card, fob or tag on the reader…';
  try {
    const until = Date.now() + 75 * 1000;
    while (Date.now() < until) {
      await new Promise((r) => setTimeout(r, 1000));
      if (mine.cancelled) return;  // readerCancel has said so
      let j;
      try {
        j = (await api('/backoffice/readers/' + encodeURIComponent(id) + '/jobs/' + job)).job;
      } catch (e) {
        if (/no such job/i.test(e.message)) { out.textContent = e.message; return; }
        continue;  // a moment without the network: the reader is still waiting, so ask again
      }
      if (mine.cancelled) return;
      if (j.state === 'done') {
        // An approved payment goes on to Stripe's sandbox: wait a little for it.
        const st = j.result && j.result.stripe;
        if (st && st.state === 'pending' && Date.now() < until) continue;
        out.innerHTML = esc(readerResultText(j)) + readerStripeHtml(id, j) + readerCheckHtml(id, j);
        const ck = j.result && j.result.check;
        if (ck && ck.state === 'pending' && Date.now() < until) continue;
        return;
      }
    }
    out.textContent = 'No answer from the reader in time.';
  } finally {
    if (readerPage.job === mine) readerPage.job = null;
    loadReaders().catch(() => {});
  }
}

/** Tells the server a job is off, again if the network drops it. */
async function readerLetGo(reader, job) {
  for (let i = 0; i < 6; i++) {
    try {
      return await api('/backoffice/readers/' + encodeURIComponent(reader) + '/jobs/' + encodeURIComponent(job) + '/cancel', { method: 'POST' });
    } catch (e) {
      if (/no such job/i.test(e.message)) return null;
      await new Promise((r) => setTimeout(r, 500 * (i + 1)));
    }
  }
  $('readers-result').textContent = 'The server could not be reached to cancel. The reader stops by itself after a minute.';
  return null;
}

/** Cancel answers at once; the reader hears of it behind the scenes. */
async function readerCancel() {
  const id = readerPage.open;
  const r = readerPage.rows.find((x) => x.reader_id === id);
  const ids = ((r && r.waiting) || []).map((j) => j.id);
  const mine = readerPage.job;
  if (mine) {
    mine.cancelled = true;
    readerPage.job = null;
    if (!ids.includes(mine.id)) ids.push(mine.id);
  }
  $('readers-result').textContent = 'Cancelled';
  $('readers-cancel').hidden = true;
  await Promise.all(ids.map((job) => readerLetGo(mine && job === mine.id ? mine.reader : id, job)));
  loadReaders().catch(() => {});
}

async function readerRename() {
  const r = readerPage.rows.find((x) => x.reader_id === readerPage.open);
  if (!r) return;
  const name = (window.prompt('Name for this reader (e.g. Bar reader)', r.name) || '').trim();
  if (!name || name === r.name) return;
  try {
    await api('/backoffice/readers/' + encodeURIComponent(r.reader_id), { method: 'PATCH', body: JSON.stringify({ name }) });
    loadReaders();
  } catch (e) {
    toast(e.message, 'error');
  }
}

async function readerRemove() {
  const r = readerPage.rows.find((x) => x.reader_id === readerPage.open);
  if (!r || !window.confirm('Remove ' + r.name + ' (' + r.reader_id + ') from this venue? It stops working here at once. To use it again, pair it with a new code.')) return;
  try {
    await api('/backoffice/readers/' + encodeURIComponent(r.reader_id), { method: 'DELETE' });
    readerPage.open = null;
    readerPage.lines = [];
    readerPage.seq = 0;
    renderReaderLog();
    loadReaders();
  } catch (e) {
    toast(e.message, 'error');
  }
}

function bindReaders() {
  const box = $('readers-list');
  if (!box || box.dataset.bound) return;
  box.dataset.bound = '1';
  box.addEventListener('click', (e) => {
    const row = e.target.closest('[data-reader]');
    if (!row || row.dataset.reader === readerPage.open) return;
    readerPage.open = row.dataset.reader;
    readerPage.seq = 0;
    readerPage.lines = [];
    renderReaders();
    renderReaderLog();
    readerPollLog();
  });
  $('readers-code').addEventListener('click', async () => {
    try {
      const r = await api('/backoffice/readers/code', { method: 'POST' });
      readerPage.code = { until: new Date(r.expires_at).getTime(), count: readerPage.rows.length };
      $('readers-code-out').innerHTML = 'Pairing code <b style="font-size:20px;letter-spacing:2px">' + esc(r.code) + '</b> for this venue, until '
        + esc(new Date(r.expires_at).toLocaleTimeString('en-GB')) + '. On the computer the reader is plugged into, open the serial monitor (115200) and send:<br><code>'
        + esc('{"op":"claim","code":"' + r.code + '"}') + '</code>';
    } catch (e) {
      toast(e.message, 'error');
    }
  });
  $('readers-read').addEventListener('click', () => readerRun('read'));
  // Refund buttons, in the result line and the recent results.
  document.addEventListener('click', (e) => {
    const b = e.target.closest && e.target.closest('[data-reader-refund]');
    if (!b) return;
    b.disabled = true;
    readerRefund(b.dataset.readerRefund, b.dataset.job);
  });
  $('readers-pay').addEventListener('click', () => readerRun('pay'));
  $('readers-check').addEventListener('click', () => readerRun('check'));
  document.addEventListener('click', (e) => {
    const b = e.target.closest && e.target.closest('[data-reader-link]');
    if (b) readerLink(b.dataset.readerLink, b.dataset.job, !!b.dataset.off);
  });
  $('readers-refresh').addEventListener('click', () => loadReaders());
  $('readers-cancel').addEventListener('click', () => readerCancel());
  $('readers-rename').addEventListener('click', () => readerRename());
  $('readers-remove').addEventListener('click', () => readerRemove());
  $('readers-update-now').addEventListener('click', () => readerUpdateNow());
  $('readers-update-auto').addEventListener('change', () => readerSetup({ auto_update: $('readers-update-auto').checked }));
  $('readers-role').addEventListener('change', () => readerSetup({ role: $('readers-role').value }));
  $('readers-buzzer').addEventListener('change', () => readerSetup({ buzzer: $('readers-buzzer').value === '' ? null : Number($('readers-buzzer').value) }));
}

/** Role or buzzer for the open reader; on the live link it takes them at once. */
async function readerSetup(change) {
  const r = readerPage.rows.find((x) => x.reader_id === readerPage.open);
  if (!r) return;
  try {
    const out = await api('/backoffice/readers/' + encodeURIComponent(r.reader_id), { method: 'PATCH', body: JSON.stringify(change) });
    r.role = out.role;
    r.buzzer = out.buzzer;
    if ('auto_update' in out) {
      if (r.update) r.update.auto = out.auto_update;
      return toast(out.auto_update ? 'Saved: this reader updates by itself when it is not in use.' : 'Saved: this reader updates only when you press Update.');
    }
    toast(r.live ? 'Saved: the reader has it now.' : 'Saved: the reader takes it when it is next online.');
  } catch (e) {
    toast(e.message, 'error');
    renderReaders();
  }
}

// ---- Member cards (owner, 2026-12-08: Vesopa Reader modes; src/reader_credentials.js) ----
// Customers › a member › Cards: link a card or tag by tapping it on one of the
// venue's readers, block it, mark it lost, or remove it. The server keeps only
// a keyed hash of the card's id; what is shown is its type and a short ref.

const READER_TECH = { ntag213: 'NTAG213 tag', ntag215: 'NTAG215 tag', ntag216: 'NTAG216 tag', ntag: 'NTAG tag', ultralight: 'Ultralight tag', ntag424: 'NTAG 424 DNA (secure)', classic: 'MIFARE Classic card', isodep: 'Smart card', phone: 'Phone or watch', applepass: 'Apple Wallet card', googlepass: 'Google Wallet card', tag: 'Card or tag' };
const READER_STATUS = { active: 'Active', blocked: 'Blocked', lost: 'Lost' };

/** An identify job's answer in words. */
function readerIdentifyText(res) {
  const what = READER_TECH[(res.credential || {}).tech] || 'Card or tag';
  if (READER_OWN[(res.credential || {}).type] && res.outcome !== 'ok') return res.message || 'That membership card could not be read.';
  if (res.reason === 'phone') return 'A phone or watch: its ID changes on every tap, so it cannot be a member card. Use the member QR in the app.';
  if (res.outcome === 'ok') return what + ': linked to ' + (res.holder.kind === 'staff' ? 'a member of staff' : 'a member');
  if (res.outcome === 'refused') return what + ': ' + (READER_STATUS[res.reason] || res.reason) + ' — refused';
  return what + ': not linked to anyone yet';
}

/** Fills #cust-cards for one member. */
function memberCards(customerId) { return holderCards('member', customerId, 'cust-cards'); }

/** The cards of one holder (member or staff) into the box [boxId], with Link, Block, Lost, Remove. */
async function holderCards(kind, holderId, boxId) {
  const box = $(boxId);
  if (!box) return;
  const refresh = () => holderCards(kind, holderId, boxId);
  let rows = [];
  let readers = [];
  try {
    rows = (await api('/backoffice/credentials?holder_kind=' + kind + '&holder_id=' + encodeURIComponent(holderId))).credentials || [];
    readers = ((await api('/backoffice/readers')).readers || []).filter((r) => r.online);
  } catch (e) {
    box.innerHTML = '<p class="muted small">' + esc(e.message) + '</p>';
    return;
  }
  const ago = (iso) => (iso ? new Date(iso).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' }) : 'never');
  box.innerHTML = (rows.length
    ? rows.map((r) => '<div class="cust-hist-row"><span>' + esc(READER_TECH[r.tech] || 'Card or tag') + ' <code>' + esc(r.ref.slice(0, 8)) + '</code>'
      + '<em>Linked ' + esc(ago(r.created_at)) + ' · last tap ' + esc(ago(r.last_seen_at)) + '</em></span>'
      + '<span><b>' + esc(READER_STATUS[r.status] || r.status) + '</b> '
      + (r.status === 'active'
        ? '<button type="button" class="btn ghost small" data-card-status="blocked" data-ref="' + esc(r.ref) + '">Block</button>'
          + '<button type="button" class="btn ghost small" data-card-status="lost" data-ref="' + esc(r.ref) + '">Lost</button>'
        : '<button type="button" class="btn ghost small" data-card-status="active" data-ref="' + esc(r.ref) + '">Unblock</button>')
      + '<button type="button" class="btn ghost small" data-card-remove="' + esc(r.ref) + '">Remove</button></span></div>').join('')
    : '<p class="muted small">' + (kind === 'staff' ? 'No card linked here (a card set on the tills still works). Link one to clock in, sign in and approve.' : 'No card or tag linked. Link one to tap in at the till.') + '</p>')
    + (readers.length
      ? '<div class="row"><select id="cust-card-reader">' + readers.map((r) => '<option value="' + esc(r.reader_id) + '">' + esc(r.name || r.reader_id) + '</option>').join('')
        + '</select> <button type="button" class="btn" data-card-link>Link a card</button></div><p class="muted small" data-card-msg></p>'
      : '<p class="muted small">To link a card, plug in a Vesopa Reader (Devices › Vesopa Readers).</p>');
  box.querySelectorAll('[data-card-status]').forEach((b) => b.addEventListener('click', async () => {
    try {
      await api('/backoffice/credentials/' + encodeURIComponent(b.dataset.ref) + '/status', { method: 'POST', body: JSON.stringify({ status: b.dataset.cardStatus }) });
    } catch (e) { toast(e.message); }
    refresh();
  }));
  box.querySelectorAll('[data-card-remove]').forEach((b) => b.addEventListener('click', async () => {
    if (!window.confirm('Remove this card? It will no longer work on the readers.')) return;
    try { await api('/backoffice/credentials/' + encodeURIComponent(b.dataset.cardRemove), { method: 'DELETE' }); } catch (e) { toast(e.message); }
    refresh();
  }));
  const link = box.querySelector('[data-card-link]');
  if (link) link.addEventListener('click', () => holderCardLink(kind, holderId, box.querySelector('select').value, box.querySelector('[data-card-msg]'), refresh));
}

/** Link a card: an identify job (purpose enrol) on the reader, then link what was tapped. */
async function holderCardLink(kind, holderId, readerId, msg, refresh) {
  const say = (t) => { if (msg) msg.textContent = t; };
  const job = 'bo-' + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
  const base = '/backoffice/readers/' + encodeURIComponent(readerId) + '/jobs/';
  try {
    await api('/backoffice/readers/' + encodeURIComponent(readerId) + '/jobs', { method: 'POST', body: JSON.stringify({ id: job, kind: 'identify', purpose: 'enrol', prompt: 'Tap the card to link' }) });
  } catch (e) { return say(e.message); }
  say('Tap the card or tag on the reader…');
  let j = null;
  const until = Date.now() + 75 * 1000;
  while (Date.now() < until) {
    await new Promise((r) => setTimeout(r, 1000));
    try { j = (await api(base + job)).job; } catch (e) { return say(e.message); }
    if (j.state === 'done') break;
  }
  const res = (j && j.result) || {};
  if (!j || j.state !== 'done') return say('No card was tapped in time.');
  if (res.status !== 'read') return say(readerResultText(j));
  if (res.reason === 'phone') return say(readerIdentifyText(res));
  if (res.holder && res.holder.kind === kind && String(res.holder.id) === String(holderId)) return say('That card is already theirs.');
  const send = (move) => api(base + job + '/link', { method: 'POST', body: JSON.stringify({ holder_kind: kind, holder_id: String(holderId), move }) });
  try {
    await send(false);
  } catch (e) {
    if (!/already linked/i.test(e.message)) return say(e.message);
    if (!window.confirm('This card belongs to someone else. Move it here?')) return say('Not moved.');
    try { await send(true); } catch (e2) { return say(e2.message); }
  }
  toast('Card linked');
  refresh();
}

/** Staff › a member of staff › Cards: a small window with their cards. */
function staffCards(id, name) {
  const root = $('modal-root');
  root.innerHTML = '<div class="modal-back" data-sc-close><div class="modal" role="dialog" aria-label="Cards">'
    + '<h3>' + esc(name) + ': cards</h3><div class="cust-history" id="staff-cards"><p class="muted small">Loading…</p></div>'
    + '<div class="cust-profile-foot"><button type="button" class="btn" data-sc-close>Close</button></div></div></div>';
  root.querySelectorAll('[data-sc-close]').forEach((el) => el.addEventListener('click', (e) => { if (e.target === el) root.innerHTML = ''; }));
  holderCards('staff', id, 'staff-cards');
}

/** Approvals by card or PIN (src/reader_staff.js), newest first. */
// ---- Secure tags (NTAG 424 DNA SUN, phase 5; src/reader_sun.js) ----

function renderSunKeys(st) {
  const el = $('readers-sun-state');
  if (!el) return;
  el.textContent = st.set
    ? 'Keys set ' + new Date(st.set_at).toLocaleString('en-GB') + ': secure tags are checked on every tap.' + (st.factory ? ' These are the factory keys (all zeros), which anyone knows: use your own for real cards.' : '')
    : 'No keys set: secure tags are read by their plain id.';
  $('readers-sun-clear').hidden = !st.set;
}

async function loadSunKeys() {
  if (!$('readers-sun')) return;
  try {
    renderSunKeys(await api('/backoffice/reader-sun-keys'));
  } catch (e) {
    $('readers-sun-state').textContent = e.message;
  }
  const save = $('readers-sun-save');
  if (save.dataset.bound) return;
  save.dataset.bound = '1';
  save.addEventListener('click', async () => {
    try {
      const st = await api('/backoffice/reader-sun-keys', { method: 'PUT', body: JSON.stringify({ meta_key: $('readers-sun-meta').value.trim(), file_key: $('readers-sun-file').value.trim() }) });
      $('readers-sun-meta').value = '';
      $('readers-sun-file').value = '';
      renderSunKeys(st);
      toast('Secure-tag keys saved.');
    } catch (e) {
      toast(e.message, 'error');
    }
  });
  $('readers-sun-clear').addEventListener('click', async () => {
    if (!window.confirm('Remove the secure-tag keys? Cards linked by a secure tap will be refused until they are set again.')) return;
    try {
      renderSunKeys(await api('/backoffice/reader-sun-keys', { method: 'DELETE' }));
    } catch (e) {
      toast(e.message, 'error');
    }
  });
}

async function loadReaderAudit() {
  const box = $('readers-audit');
  if (!box) return;
  try {
    const rows = (await api('/backoffice/reader-audit')).audit || [];
    const WHAT = { refund: 'Refund', void: 'Void', no_sale: 'No sale', price: 'Price change', discount: 'Discount', other: 'Manager key' };
    box.innerHTML = rows.length
      ? '<table class="table small"><thead><tr><th>When</th><th>What</th><th>Asked by</th><th>Approved by</th><th>How</th><th>Detail</th></tr></thead><tbody>'
        + rows.map((a) => '<tr><td>' + esc(new Date(a.at).toLocaleString('en-GB', { dateStyle: 'short', timeStyle: 'short' })) + '</td><td>' + esc(WHAT[a.action] || a.action)
          + '</td><td>' + esc(a.asked_by || '—') + '</td><td>' + esc(a.approved_by || '—') + '</td><td>' + esc(a.via === 'card' ? 'Card' : 'PIN')
          + '</td><td>' + esc(a.detail || '') + '</td></tr>').join('') + '</tbody></table>'
      : '<p class="muted small">No approvals yet.</p>';
  } catch (e) {
    box.innerHTML = '<p class="muted small">' + esc(e.message) + '</p>';
  }
}

document.addEventListener('click', (e) => {
  const b = e.target.closest && e.target.closest('[data-staff-cards]');
  if (!b) return;
  const [id, ...name] = b.dataset.staffCards.split('|');
  staffCards(id, name.join('|'));
});
