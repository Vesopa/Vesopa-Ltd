/**
 * Accounting (Xero): connect the venue's Xero organisation, choose which Xero
 * accounts and tax rates the takings go to, and see or send each day
 * (src/xero.js on the server, 2026-12-15).
 *
 * Loaded before app.js, like stock.js: app.js's view map names loadXero, and
 * it uses app.js's `$`, `api`, `esc`, `toast` and `confirmDialog` only from
 * inside a call.
 */

/* global $, api, esc, toast, confirmDialog, may */

const XERO_FIXED = [
  ['sales_default', 'Sales (default)', 'Products with no accounting code on them, their sub department or department.', false],
  ['service', 'Service charge', 'Leave empty to use the default sales account.', false],
  ['gratuity', 'Gratuities / tips', 'Usually a liability you pay out to staff.', false],
  ['voucher', 'Vouchers taken off a bill', '', false],
  ['points', 'Loyalty points redeemed', '', false],
  ['deposit', 'Deposits used', 'Usually the deposits-held liability.', false],
  ['refunds', 'Refunds', 'Leave empty to take refunds off the account each item was sold into.', false],
  ['rounding', 'Rounding and differences', 'Pennies between sales and payments.', false],
];
const XERO_TENDER_NAMES = { cash: 'Cash', card: 'Card', giftcard: 'Gift card', gift_card: 'Gift card', voucher: 'Voucher', deposit: 'Deposit', points: 'Points', account: 'On account', manual_card: 'Manual card' };

let xeroState = null;

const xeroMoney = (minor) => (minor == null ? '' : `£${(Number(minor) / 100).toFixed(2)}`);
const xeroSay = (t, kind) => { const el = $('xero-msg'); if (el) { el.textContent = t || ''; el.className = `small ${kind === 'error' ? 'error' : 'muted'}`; } };

async function loadXero() {
  const params = new URLSearchParams(location.search);
  const back = params.get('xero');
  if (back) {
    if (back === 'connected') toast('Xero connected');
    else if (back === 'choose') toast('Choose the Xero organisation');
    else if (back === 'failed') toast('Xero was not connected', 'error');
    params.delete('xero');
    history.replaceState(null, '', location.pathname + (params.toString() ? `?${params}` : ''));
  }
  try {
    xeroState = await api('/xero/status');
  } catch (e) {
    $('xero-body').innerHTML = `<div class="card rd-card"><p class="error">${esc(e.message)}</p></div>`;
    return;
  }
  xeroRender();
}

function xeroRender() {
  const s = xeroState;
  const admin = typeof may !== 'function' || may('accounting.xero.connect');
  const body = $('xero-body');
  if (!s.configured) {
    body.innerHTML = '<div class="card rd-card"><h3>Xero is not set up on this server</h3><p class="muted small">Vesopa support adds the Xero app\'s client ID (XERO_CLIENT_ID) to the server.</p></div>';
    return;
  }
  if (!s.connected) {
    body.innerHTML = `<div class="card rd-card xero-hero">
      <h3>Send your takings to Xero</h3>
      <p class="muted">Every night, yesterday's sales go to Xero as one invoice with a payment for each way people paid (cash, card, gift cards…), so the bank feed matches and VAT is right.</p>
      ${s.status === 'expired' ? `<p class="error small">${esc(s.last_error || 'The Xero connection expired or was removed in Xero.')} Nothing is sent until it is connected again.</p>` : ''}
      ${admin ? '<button class="btn primary" id="xero-connect">Connect to Xero</button>' : '<p class="muted small">An admin connects Xero.</p>'}
      <span id="xero-msg" class="small"></span></div>`;
    if (admin) $('xero-connect').onclick = xeroConnect;
    return;
  }
  // Several organisations allowed in one sign-in: the venue picks one and
  // Vesopa disconnects itself from the others (Xero certification).
  const orgs = s.tenants.length > 1
    ? `<label class="field"><span>Which organisation gets the takings?</span><select id="xero-tenant" ${admin ? '' : 'disabled'}>
        <option value="">Choose…</option>${s.tenants.map((t) => `<option value="${esc(t.id)}" ${t.id === s.tenant_id ? 'selected' : ''}>${esc(t.name)}</option>`).join('')}</select>
        <small class="muted">Vesopa disconnects from the other organisations you allowed.</small></label>`
    : '';
  const currency = s.base_currency && s.venue_currency && s.base_currency !== s.venue_currency
    ? `<p class="error small">This organisation's currency is ${esc(s.base_currency)}, the tills take ${esc(s.venue_currency)}. Days are sent in ${esc(s.venue_currency)}: switch on that currency in Xero (Settings, Currencies) or connect the right organisation.</p>`
    : '';
  body.innerHTML = `
    <div class="card rd-card">
      <div class="pp-head"><h3 style="margin:0">Connected to ${esc(s.organisation || 'Xero')}</h3>
        ${admin ? '<button class="btn" id="xero-disconnect">Disconnect</button>' : ''}</div>
      ${!s.tenant_id ? '<p class="error small">Choose which organisation the takings go to.</p>' : ''}
      ${orgs}
      ${currency}
      ${s.last_error ? `<p class="error small">Last problem: ${esc(s.last_error)}</p>` : ''}
      <div class="grid2">
        <label class="check"><input type="checkbox" id="xero-auto" ${s.auto_send ? 'checked' : ''} ${admin ? '' : 'disabled'}> Send each day automatically (after 5am)</label>
        <label class="check"><input type="checkbox" id="xero-bysite" ${s.by_site ? 'checked' : ''} ${admin ? '' : 'disabled'}> One invoice per site</label>
        <label class="field"><span>Trading day starts at</span><select id="xero-hour" ${admin ? '' : 'disabled'}>${[0, 1, 2, 3, 4, 5, 6].map((h) => `<option value="${h}" ${h === s.day_start_hour ? 'selected' : ''}>${String(h).padStart(2, '0')}:00</option>`).join('')}</select></label>
        <label class="field"><span>First day to send</span><input type="date" id="xero-start" value="${esc(s.start_day || '')}" ${admin ? '' : 'disabled'}></label>
      </div>
      ${admin ? '<button class="btn" id="xero-settings-save">Save settings</button>' : ''}
      <span id="xero-msg" class="small"></span>
    </div>
    <div class="card rd-card" id="xero-mapping-card"><h3>Accounts</h3><p class="muted small">Loading the accounts from Xero…</p></div>
    <div class="card rd-card">
      <div class="pp-head"><h3 style="margin:0">Days</h3>
        <span><input type="date" id="xero-day" value="${xeroYesterday()}"> <button class="btn" id="xero-preview">Preview</button> <button class="btn primary" id="xero-send">Send</button></span></div>
      <div id="xero-preview-box"></div>
      <table><thead><tr><th>Day</th><th>Site</th><th>Status</th><th>Sales</th><th>Paid</th><th>Note</th><th></th></tr></thead>
      <tbody id="xero-days">${xeroDayRows(s.days)}</tbody></table>
    </div>`;
  if (admin) {
    $('xero-disconnect').onclick = xeroDisconnect;
    $('xero-settings-save').onclick = xeroSaveSettings;
    if ($('xero-tenant')) $('xero-tenant').onchange = async (e) => {
      if (!e.target.value) return;
      try { xeroState = await api('/xero/tenant', { method: 'POST', body: JSON.stringify({ tenant_id: e.target.value }) }); xeroRender(); }
      catch (err) { toast(err.message, 'error'); }
    };
  }
  $('xero-preview').onclick = () => xeroPreview($('xero-day').value);
  $('xero-send').onclick = () => xeroSend($('xero-day').value, false);
  $('xero-days').onclick = (e) => {
    const b = e.target.closest('button[data-day]');
    if (!b) return;
    if (b.dataset.act === 'preview') { $('xero-day').value = b.dataset.day; xeroPreview(b.dataset.day); }
    else xeroSend(b.dataset.day, b.dataset.act === 'force');
  };
  if (s.tenant_id) xeroLoadMapping(admin);
}

function xeroYesterday() {
  const d = new Date(Date.now() - 86400000);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

const XERO_STATUS = { removed: ['Removed in Xero', 'warn'], sent: ['Sent', 'ok'], held: ['Needs a look', 'warn'], failed: ['Failed', 'bad'], empty: ['No sales', 'muted'] };
function xeroDayRows(days) {
  if (!days || !days.length) return '<tr><td colspan="7" class="muted">Nothing sent yet.</td></tr>';
  return days.map((d) => {
    const [label, tone] = XERO_STATUS[d.status] || [d.status, 'muted'];
    const site = d.site_id > 0 ? `Site ${d.site_id}` : d.site_id < 0 ? 'Not in a site' : 'All';
    const act = d.status === 'held'
      ? `<button class="btn small" data-act="preview" data-day="${esc(d.day)}">Look</button> <button class="btn small" data-act="force" data-day="${esc(d.day)}">Send anyway</button>`
      : d.status === 'empty' ? '' : `<button class="btn small" data-act="send" data-day="${esc(d.day)}">${d.status === 'sent' ? 'Resend' : 'Try again'}</button>`;
    return `<tr><td>${esc(d.day)}</td><td>${site}</td><td><span class="pill pill-${tone}">${esc(label)}</span>${d.type === 'ACCRECCREDIT' ? ' <span class="muted small">credit note</span>' : ''}</td>
      <td>${xeroMoney(d.gross_minor)}</td><td>${xeroMoney(d.paid_minor)}</td><td class="small">${esc(d.message || '')}</td><td>${act}</td></tr>`;
  }).join('');
}

/**
 * Xero's sign-in in a window (a tab, on an iPad) of its own, so this page
 * stays where it is (owner's recording, 2026-12-15: signed in at Xero,
 * followed a link there, came back, "and where it left us?"). The window
 * tells this page when it is done and closes itself; this page then shows
 * the connection. If the window cannot open, the old way: this tab goes.
 */
async function xeroConnect() {
  xeroSay('Opening Xero…');
  let win = null;
  try { win = window.open('', 'vesopa-xero'); } catch { win = null; }
  try {
    const r = await api('/xero/connect', { method: 'POST', body: JSON.stringify({ return_to: location.pathname }) });
    if (win && !win.closed) {
      win.location.href = r.url;
      xeroSay('Sign in to Xero in the new window. This page updates by itself when you are done.');
    } else {
      location.href = r.url;
    }
  } catch (e) {
    if (win && !win.closed) win.close();
    xeroSay(e.message, 'error');
  }
}
window.addEventListener('message', (e) => {
  if (e.origin !== location.origin || !e.data || e.data.type !== 'vesopa:xero') return;
  xeroSay(e.data.ok ? 'Xero is connected.' : 'Xero was not connected.', e.data.ok ? '' : 'error');
  loadXero();
});
// Xero's own pages may cut the link back to this one; coming back to this tab
// after starting a connection shows how it went either way.
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible' && /new window/.test(($('xero-msg') || {}).textContent || '')) loadXero();
});

async function xeroDisconnect() {
  const yes = await confirmDialog('Nothing more is sent until Xero is connected again. What is already in Xero stays there.',
    { title: 'Disconnect Xero?', confirmLabel: 'Disconnect', danger: true });
  if (!yes) return;
  try { xeroState = await api('/xero/disconnect', { method: 'POST' }); xeroRender(); toast('Xero disconnected'); }
  catch (e) { toast(e.message, 'error'); }
}

async function xeroSaveSettings() {
  try {
    xeroState = await api('/xero/settings', { method: 'PUT', body: JSON.stringify({
      auto_send: $('xero-auto').checked, by_site: $('xero-bysite').checked,
      day_start_hour: Number($('xero-hour').value), start_day: $('xero-start').value || null,
    }) });
    xeroRender();
    toast('Saved');
  } catch (e) { toast(e.message, 'error'); }
}

async function xeroLoadMapping(admin) {
  const card = $('xero-mapping-card');
  let acc;
  let map;
  try {
    [acc, map] = await Promise.all([api('/xero/accounts'), api('/xero/mapping')]);
  } catch (e) {
    if (card.isConnected) card.innerHTML = `<h3>Accounts</h3><p class="error small">${esc(e.message)}</p>`;
    return;
  }
  // The page was drawn again while Xero answered (another load, a save): that
  // drawing has its own card and its own load.
  if (!card.isConnected) return;
  const m = map.mapping || {};
  const opts = (list, val, empty) => `<option value="">${esc(empty)}</option>${list.map((a) => `<option value="${esc(a.code)}" ${a.code === val ? 'selected' : ''}>${esc(a.code)} · ${esc(a.name)}</option>`).join('')}`;
  const income = acc.accounts.filter((a) => a.class !== 'ASSET' || a.type !== 'BANK');
  const payable = acc.accounts.filter((a) => a.payments);
  const taxOpts = (val) => `<option value="">Choose…</option>${acc.tax_rates.map((t) => `<option value="${esc(t.type)}" ${t.type === val ? 'selected' : ''}>${esc(t.name)} (${t.rate}%)</option>`).join('')}`;
  const dis = admin ? '' : 'disabled';
  card.innerHTML = `
    <h3>Accounts</h3>
    <p class="muted small">Products go to the accounting code on the product, else its sub department, else its department (Menu &amp; Products), else the default below. Use Xero account codes.</p>
    <div class="grid2">${XERO_FIXED.map(([k, label, hint]) => `<label class="field"><span>${esc(label)}</span>
      <select data-xk="${k}" ${dis}>${opts(income, m[k], k === 'sales_default' ? 'Choose…' : 'Same as default')}</select>${hint ? `<small class="muted">${esc(hint)}</small>` : ''}</label>`).join('')}</div>
    <h4>Payments go into</h4>
    <p class="muted small">Only bank accounts and accounts with "Enable payments to this account" ticked in Xero are listed. Card takings usually go to a card clearing account the settlements are matched against.</p>
    <div class="grid2">${map.tenders.map((t) => `<label class="field"><span>${esc(XERO_TENDER_NAMES[t] || t)}</span>
      <select data-xt="${esc(t)}" ${dis}>${opts(payable, (m.tender || {})[t], 'Choose…')}</select></label>`).join('')}</div>
    <h4>VAT</h4>
    <p class="muted small">Nothing is chosen for you: pick the Xero tax rate for each VAT rate your tills use.</p>
    <div class="grid2">${map.vat_rates.map((r) => {
      const hint = !(m.tax || {})[r] ? xeroGuessTax(acc.tax_rates, r) : null;
      return `<label class="field"><span>Sales at ${esc(r)}% VAT</span>
      <select data-xv="${esc(r)}" ${dis}>${taxOpts((m.tax || {})[r] || '')}</select>${hint ? `<small class="muted">Usually: ${esc(hint.name)}</small>` : ''}</label>`;
    }).join('')}
      <label class="field"><span>Outside VAT (service, tips, differences)</span><select id="xero-novat" ${dis}>${taxOpts(m.no_vat_tax || '')}</select>
      ${m.no_vat_tax ? '' : '<small class="muted">Usually: No VAT</small>'}</label></div>
    ${admin ? '<button class="btn primary" id="xero-map-save">Save accounts</button>' : ''}`;
  if (admin) card.querySelector('#xero-map-save').onclick = xeroSaveMapping;
}

/** A hint shown under a VAT rate (never chosen for the venue: Xero certification, checkpoint 7). */
function xeroGuessTax(rates, r) {
  const n = Number(r);
  return rates.find((t) => t.rate === n && /output|sales|income/i.test(t.name + t.type)) || rates.find((t) => t.rate === n) || null;
}

async function xeroSaveMapping() {
  const body = { tender: {}, tax: {} };
  document.querySelectorAll('#xero-mapping-card [data-xk]').forEach((s) => { if (s.value) body[s.dataset.xk] = s.value; });
  document.querySelectorAll('#xero-mapping-card [data-xt]').forEach((s) => { if (s.value) body.tender[s.dataset.xt] = s.value; });
  document.querySelectorAll('#xero-mapping-card [data-xv]').forEach((s) => { if (s.value) body.tax[s.dataset.xv] = s.value; });
  body.no_vat_tax = $('xero-novat').value;
  if (!body.sales_default) { toast('Choose the default sales account', 'error'); return; }
  if (!body.no_vat_tax) { toast('Choose the Xero tax rate for money outside VAT', 'error'); return; }
  const missingVat = [...document.querySelectorAll('#xero-mapping-card [data-xv]')].filter((s) => !s.value).map((s) => s.dataset.xv + '%');
  if (missingVat.length) { toast(`Choose a Xero tax rate for ${missingVat.join(', ')} VAT`, 'error'); return; }
  try { await api('/xero/mapping', { method: 'PUT', body: JSON.stringify(body) }); toast('Accounts saved'); xeroState = await api('/xero/status'); }
  catch (e) { toast(e.message, 'error'); }
}

async function xeroPreview(day) {
  const box = $('xero-preview-box');
  box.innerHTML = '<p class="muted small">Working it out…</p>';
  try {
    const r = await api(`/xero/days/${encodeURIComponent(day)}/preview`);
    box.innerHTML = r.units.map((u) => `
      <div class="xero-preview">
        <h4>${esc(u.reference)}${u.site ? ` · ${esc(u.site)}` : ''} ${u.type === 'ACCRECCREDIT' ? '<span class="pill pill-warn">credit note</span>' : ''}</h4>
        ${u.empty ? '<p class="muted small">No sales that day.</p>' : `
        <table><thead><tr><th>Line</th><th>Account</th><th>Tax</th><th>Amount</th></tr></thead><tbody>
          ${u.lines.map((l) => `<tr><td>${esc(l.Description)}</td><td>${esc(l.AccountCode || '—')}</td><td>${esc(l.TaxType || '—')}</td><td>£${l.UnitAmount.toFixed(2)}</td></tr>`).join('')}
        </tbody></table>
        <table><thead><tr><th>Paid by</th><th>Into</th><th>Amount</th></tr></thead><tbody>
          ${u.payments.map((p) => `<tr><td>${esc(XERO_TENDER_NAMES[p.method] || p.method)}</td><td>${esc(p.account || '—')}</td><td>£${p.amount.toFixed(2)}</td></tr>`).join('')}
        </tbody></table>`}
        ${u.problems.length ? `<ul class="error small">${u.problems.map((p) => `<li>${esc(p)}</li>`).join('')}</ul>` : ''}
      </div>`).join('');
  } catch (e) { box.innerHTML = `<p class="error small">${esc(e.message)}</p>`; }
}

async function xeroSend(day, force) {
  if (force) {
    const yes = await confirmDialog(`Its sales and payments do not add up. The difference goes to the rounding account in Xero.`,
      { title: `Send ${day} anyway?`, confirmLabel: 'Send anyway' });
    if (!yes) return;
  }
  try {
    const r = await api(`/xero/days/${encodeURIComponent(day)}/send`, { method: 'POST', body: JSON.stringify({ force }) });
    const bad = r.results.find((x) => x.status === 'failed' || x.status === 'held');
    toast(bad ? `${day}: ${bad.message || bad.status}` : `${day} sent to Xero`, bad ? 'error' : 'ok');
    xeroState = await api('/xero/status');
    $('xero-days').innerHTML = xeroDayRows(xeroState.days);
  } catch (e) { toast(e.message, 'error'); }
}
