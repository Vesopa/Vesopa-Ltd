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

const readerPage = { rows: [], open: null, seq: 0, timer: null, lines: [] };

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
}

function renderReaders() {
  const box = $('readers-list');
  if (!readerPage.rows.length) {
    box.innerHTML = '<p class="muted small">No reader has joined this venue yet. Get a pairing code below and type it into the reader.</p>';
    return;
  }
  box.innerHTML = readerPage.rows.map((r) => '<div class="reader-row' + (r.reader_id === readerPage.open ? ' open' : '') + '" data-reader="' + esc(r.reader_id) + '">'
    + '<b>' + esc(r.name) + '</b> <span class="muted small">' + esc(r.reader_id) + (r.fw ? ' &middot; firmware ' + esc(r.fw) : '')
    + (r.local ? ' &middot; ' + esc(r.local.ip) : '') + ' &middot; heard ' + esc(readerAgo(r.seen_at)) + '</span> '
    + (r.online ? '<span class="pill on">Connected</span>' : '<span class="pill bad">Offline</span>')
    + (r.busy ? ' <span class="pill">Waiting for a card</span>' : '')
    + '</div>').join('');
  const r = readerPage.rows.find((x) => x.reader_id === readerPage.open);
  $('readers-actions').hidden = !r;
  $('readers-log-title').textContent = r ? 'Live log: ' + r.name + (r.online ? '' : ' (offline: the last lines it sent)') : '';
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
    if (++n % 5 === 0) loadReaders().catch(() => {});
  }, 2000);
  readerPollLog();
}

async function readerRun(kind) {
  const id = readerPage.open;
  if (!id) return;
  let amount = 0;
  if (kind === 'pay') {
    const v = Number(String(window.prompt('Test payment amount in £ (no money is taken)', '1.00') || '').replace(/[£\s]/g, ''));
    if (!(v > 0 && v <= 10000)) return;
    amount = Math.round(v * 100);
  }
  const job = 'bo-' + Date.now().toString(36) + Math.random().toString(36).slice(2, 6);
  const out = $('readers-result');
  try {
    await api('/backoffice/readers/' + encodeURIComponent(id) + '/jobs', { method: 'POST', body: JSON.stringify({ id: job, kind, amount_minor: amount }) });
  } catch (e) {
    out.textContent = e.message;
    return;
  }
  out.textContent = kind === 'pay' ? 'Tap a card or phone on the reader (test payment, £' + (amount / 100).toFixed(2) + ')…' : 'Tap a card or tag on the reader…';
  const until = Date.now() + 75 * 1000;
  while (Date.now() < until) {
    await new Promise((r) => setTimeout(r, 1000));
    try {
      const j = (await api('/backoffice/readers/' + encodeURIComponent(id) + '/jobs/' + job)).job;
      if (j.state !== 'done') continue;
      const res = j.result || {};
      const c = res.card || {};
      out.textContent = res.status === 'approved'
        ? 'Approved (test, no money taken): ' + (c.scheme || 'card') + (c.last4 ? ' •••• ' + c.last4 : '') + (c.expiry ? ', expires ' + c.expiry : '') + (c.wallet ? ', phone or watch' : '')
        : res.status === 'read' ? 'Read: ' + (c.uid || '?')
          : (res.status || 'error') + (res.message ? ': ' + res.message : '');
      return;
    } catch (e) {
      out.textContent = e.message;
      return;
    }
  }
  out.textContent = 'No answer from the reader in time.';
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
      $('readers-code-out').innerHTML = 'Pairing code <b style="font-size:20px;letter-spacing:2px">' + esc(r.code) + '</b> for this venue, until '
        + esc(new Date(r.expires_at).toLocaleTimeString('en-GB')) + '. On the computer the reader is plugged into, open the serial monitor (115200) and send:<br><code>'
        + esc('{"op":"claim","code":"' + r.code + '"}') + '</code>';
    } catch (e) {
      toast(e.message, 'error');
    }
  });
  $('readers-read').addEventListener('click', () => readerRun('read'));
  $('readers-pay').addEventListener('click', () => readerRun('pay'));
  $('readers-refresh').addEventListener('click', () => loadReaders());
}
