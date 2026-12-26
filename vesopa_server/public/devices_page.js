/**
 * Devices, redesigned (owner, 2026-12-07: "Redesign the Devices page ... collapsed and expand options
 * and data and analytics and changes and live reading options with icons and proper Vesopa branding.
 * I just cannot find anything there, the page is too big").
 *
 * Seven tabs instead of fourteen cards in a row; every section a panel that opens and closes (and
 * stays as left, per browser); "Find on this page" across every tab; figures at the top, "Needs a
 * look", what is plugged in, and the latest changes on Overview; Live refreshes the figures every
 * 30 seconds. The sections' contents are still filled by the same loaders (app.js loadDevices,
 * lan.js, terminals.js, readers.js): this file only arranges, summarises and counts what they show,
 * so a loader changed later still lands in the right place.
 *
 * Loaded before app.js like the other page scripts; uses its `$`, `esc` and `loadDevices` only from
 * inside a call.
 */

/* global $, esc, loadDevices, readerPage */

const DV_ICONS = {
  // Stroke icons, 24-unit grid, drawn for the back office in the style of the rest of its symbols.
  gauge: '<path d="M12 14l4-4"/><path d="M3.3 19a9 9 0 1 1 17.4 0"/>',
  monitor: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/>',
  nfc: '<path d="M6 8.5a6 6 0 0 1 0 7"/><path d="M9.5 6a10 10 0 0 1 0 12"/><path d="M13 3.5a14 14 0 0 1 0 17"/><path d="M17 8.5a6 6 0 0 1 0 7"/>',
  wifi: '<path d="M2 8.8a15 15 0 0 1 20 0"/><path d="M5 12.5a10 10 0 0 1 14 0"/><path d="M8.5 16a5 5 0 0 1 7 0"/><circle cx="12" cy="19.5" r=".8"/>',
  package: '<path d="M21 8l-9-5-9 5 9 5 9-5z"/><path d="M3 8v8l9 5 9-5V8"/><path d="M12 13v8"/>',
  tv: '<rect x="2" y="5" width="20" height="13" rx="2"/><path d="M8 21h8M9 2l3 3 3-3"/>',
  history: '<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/><path d="M12 7v5l3 2"/>',
  alert: '<path d="M10.3 3.9L1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z"/><path d="M12 9v4M12 17h.01"/>',
  chart: '<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>',
  terminal: '<rect x="5" y="2" width="14" height="20" rx="2"/><path d="M9 6h6M9 18h6"/><rect x="8" y="9" width="8" height="5" rx="1"/>',
  phone: '<rect x="6" y="2" width="12" height="20" rx="2"/><path d="M11 18h2"/>',
  cpu: '<rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 2v4M15 2v4M9 18v4M15 18v4M2 9h4M2 15h4M18 9h4M18 15h4"/>',
  key: '<circle cx="8" cy="15" r="4"/><path d="M11 12l9-9M17 6l3 3M15 8l2 2"/>',
  shield: '<path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><path d="M9 12l2 2 4-4"/>',
  printer: '<path d="M6 9V2h12v7"/><rect x="2" y="9" width="20" height="8" rx="2"/><path d="M6 14h12v8H6z"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="M21 21l-4.3-4.3"/>',
  expand: '<path d="M7 15l5 5 5-5M7 9l5-5 5 5"/>',
  collapse: '<path d="M7 20l5-5 5 5M7 4l5 5 5-5"/>',
  refresh: '<path d="M21 12a9 9 0 0 1-15.5 6.3L3 16"/><path d="M3 12a9 9 0 0 1 15.5-6.3L21 8"/><path d="M21 3v5h-5M3 21v-5h5"/>',
  card: '<rect x="2" y="5" width="20" height="14" rx="2"/><path d="M2 10h20M6 15h4"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  check: '<path d="M20 6L9 17l-5-5"/>',
  vesopa: '<path d="M4 5l8 14 8-14" stroke-width="2.6"/>',
};

function dvIcon(name) {
  const body = DV_ICONS[name];
  return body ? '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + body + '</svg>' : '';
}

const dvState = {
  tab: 'overview',
  open: {},
  timer: null,
  liveTimer: null,
  bound: false,
};

function dvSave() {
  try {
    localStorage.setItem('dv-tab', dvState.tab);
    localStorage.setItem('dv-open', JSON.stringify(dvState.open));
  } catch (e) {
    // private browsing: nothing kept
  }
}

function dvLoad() {
  try {
    dvState.tab = localStorage.getItem('dv-tab') || 'overview';
    dvState.open = JSON.parse(localStorage.getItem('dv-open') || '{}') || {};
  } catch (e) {
    dvState.open = {};
  }
}

const dvPage = () => $('view-devices');
const dvPanels = () => [...dvPage().querySelectorAll('.dv-panel')];

function dvShowTab(tab) {
  const page = dvPage();
  if (!page.querySelector('.dv-tab[data-tab="' + tab + '"]')) tab = 'overview';
  dvState.tab = tab;
  page.querySelectorAll('.dv-tab').forEach((t) => { t.hidden = t.dataset.tab !== tab; });
  page.querySelectorAll('.dv-tab-btn').forEach((b) => {
    const on = b.dataset.tab === tab;
    b.classList.toggle('active', on);
    b.setAttribute('aria-selected', on ? 'true' : 'false');
  });
  dvSave();
}

/** Find on this page: every tab at once, matching panels opened, the rest hidden. */
function dvFind(q) {
  const page = dvPage();
  const query = q.trim().toLowerCase();
  const note = $('dv-find-note');
  if (!query) {
    page.classList.remove('dv-finding');
    dvPanels().forEach((p) => { p.classList.remove('dv-miss'); p.open = !!dvState.open[p.dataset.panel] || p.dataset.panel === 'attention'; });
    dvShowTab(dvState.tab);
    note.hidden = true;
    return;
  }
  page.classList.add('dv-finding');
  page.querySelectorAll('.dv-tab').forEach((t) => { t.hidden = false; });
  page.querySelectorAll('.dv-tab-btn').forEach((b) => { b.classList.remove('active'); b.setAttribute('aria-selected', 'false'); });
  let hits = 0;
  dvPanels().forEach((p) => {
    const hit = !p.hidden && p.textContent.toLowerCase().includes(query);
    p.classList.toggle('dv-miss', !hit);
    if (hit) { p.open = true; hits += 1; }
  });
  note.hidden = false;
  note.textContent = hits ? hits + ' section' + (hits === 1 ? '' : 's') + ' mention "' + q.trim() + '".' : 'Nothing on this page mentions "' + q.trim() + '".';
}

// ---- Figures -------------------------------------------------------------------

const dvText = (el) => (el ? el.textContent.replace(/\s+/g, ' ').trim() : '');
// A row's own cells: the new back office adds a summary cell of its own at
// the front of a narrow list's rows (v2.js compactRow), which is not one of
// them (owner's iPad, 2026-12-17: "Latest changes" showed the date twice).
const dvCells = (tr) => tr.querySelectorAll(':scope > td:not(.v2-sum):not(.v2-sum-foot)');
const dvRows = (id) => [...(($(id) && $(id).querySelectorAll('tbody tr')) || [])];

function dvMachines() {
  return dvRows('devices-list').map((tr) => {
    const td = dvCells(tr);
    return { name: dvText(td[0]), kind: dvText(td[1]), version: dvText(td[2]), on: !!tr.querySelector('.pill.on'), when: dvText(td[4]) };
  });
}

function dvKpi(icon, label, value, hint, tone, tab) {
  return '<button type="button" class="dv-kpi ' + (tone || '') + '" data-dv-goto="' + tab + '">'
    + '<span class="dv-kpi-ico">' + dvIcon(icon) + '</span>'
    + '<span class="dv-kpi-label">' + esc(label) + '</span>'
    + '<span class="dv-kpi-value">' + esc(String(value)) + '</span>'
    + (hint ? '<span class="dv-kpi-hint">' + esc(hint) + '</span>' : '') + '</button>';
}

function dvSum(id, text, tone) {
  const el = dvPage().querySelector('[data-sum="' + id + '"]');
  if (!el) return;
  el.textContent = text || '';
  el.className = 'dv-sum' + (tone ? ' ' + tone : '');
}

/** What needs a look, gathered from what each section shows. */
function dvAttention() {
  const items = [];
  const add = (tone, tab, text, detail) => items.push({ tone, tab, text, detail: detail || '' });
  const machines = dvMachines();
  const readers = (typeof readerPage !== 'undefined' && readerPage.rows) || [];
  readers.filter((r) => !r.online).forEach((r) => add('bad', 'readers', r.name + ' (' + r.reader_id + ') is offline'));
  readers.filter((r) => (r.waiting || []).length).forEach((r) => add('', 'readers', r.name + ' is waiting for a card'));
  document.querySelectorAll('#devices-health .hw-warn li').forEach((li) => {
    const row = li.closest('.hw-row');
    add('amber', 'network', (row ? dvText(row.querySelector('summary b')) + ': ' : '') + dvText(li));
  });
  // One plain sentence per device, the technical part (kind, version,
  // address) on a quiet second line (owner, 2026-12-15: "this section is just
  // going above my head ... the text. Can it be improved?").
  const lanRows = new Map();
  document.querySelectorAll('#lan-list .pill.bad, #lan-list .pill.amber').forEach((pill) => {
    const row = pill.closest('tr, li, .lan-row, div');
    if (!row) return;
    const name = dvText(row.querySelector('strong')) || 'A device';
    const said = dvText(pill);
    const words = pill.title === 'Cannot reach' ? `cannot reach ${said}`
      : /not linked/i.test(said) ? 'is not linked to the other tills'
        : said.toLowerCase();
    const cells = dvCells(row);
    const detail = [dvText(row.querySelector('strong + br + span, .muted.small')), cells[2] ? dvText(cells[2]) : ''].filter((x) => x && x !== '—').join(' · ');
    const was = lanRows.get(row);
    if (was) { was.words.push(words); return; }
    const item = { tone: pill.classList.contains('bad') ? 'bad' : 'amber', tab: 'network', name, words: [words], detail };
    lanRows.set(row, item);
  });
  lanRows.forEach((i) => add(i.tone, i.tab, `${i.name} ${i.words.slice(0, 2).join(' and ')}${i.words.length > 2 ? ` and ${i.words.length - 2} more` : ''}`, i.detail));
  dvRows('app-installs').forEach((tr) => {
    const pill = tr.querySelector('.pill.amber');
    if (pill) add('amber', 'apps', dvText(dvCells(tr)[0]) + ' on ' + dvText(dvCells(tr)[1]) + ': ' + dvText(pill));
  });
  const week = Date.now() - 7 * 86400 * 1000;
  machines.filter((m) => !m.on).forEach((m) => {
    const [d, t] = m.when.split(', ');
    const [dd, mm, yy] = (d || '').split('/').map(Number);
    const at = yy ? new Date(yy, mm - 1, dd).getTime() : 0;
    if (at && at < week) add('', 'devices', m.name + ' (' + m.kind + ') has not been seen since ' + (d || '') + (t ? ' ' + t.slice(0, 5) : ''));
  });
  return items;
}

function dvRender() {
  const page = dvPage();
  if (!page) return;
  const machines = dvMachines();
  const on = machines.filter((m) => m.on).length;
  const readers = (typeof readerPage !== 'undefined' && readerPage.rows) || [];
  const readersOn = readers.filter((r) => r.online).length;
  const terminals = dvRows('terminals-list').filter((tr) => !tr.classList.contains('muted'));
  const apps = dvRows('app-installs');
  const updating = apps.filter((tr) => tr.querySelector('.pill.amber')).length;
  const attention = dvAttention();

  $('dv-kpis').innerHTML = [
    dvKpi('monitor', 'Machines', machines.length, on + ' on now', on ? 'ok' : '', 'devices'),
    dvKpi('terminal', 'Terminals', terminals.length, 'licensed', '', 'devices'),
    dvKpi('nfc', 'Vesopa Readers', readers.length, readers.length ? readersOn + ' connected' : 'none yet', readers.length && readersOn === readers.length ? 'ok' : readers.length ? 'bad' : '', 'readers'),
    dvKpi('package', 'Apps', apps.length, updating ? updating + ' updating' : 'all up to date', updating ? 'amber' : apps.length ? 'ok' : '', 'apps'),
    dvKpi('alert', 'Needs a look', attention.length, attention.length ? 'see Overview' : 'all fine', attention.length ? 'amber' : 'ok', 'overview'),
  ].join('');

  // Overview
  $('dv-attention').innerHTML = attention.length
    ? '<ul class="dv-list">' + attention.slice(0, 12).map((a) => '<li class="' + a.tone + '"><button type="button" class="dv-link" data-dv-goto="' + a.tab + '"><span class="dv-say">' + esc(a.text) + '</span>' + (a.detail ? '<small class="dv-detail">' + esc(a.detail) + '</small>' : '') + '</button></li>').join('') + '</ul>'
    : '<p class="dv-allfine">' + dvIcon('check') + ' Nothing needs a look right now.</p>';
  const kinds = {};
  machines.forEach((m) => { kinds[m.kind || 'Other'] = (kinds[m.kind || 'Other'] || 0) + 1; });
  if (readers.length) kinds['Vesopa Reader'] = readers.length;
  const max = Math.max(1, ...Object.values(kinds));
  $('dv-kinds').innerHTML = Object.keys(kinds).length
    ? '<div class="dv-bars">' + Object.entries(kinds).sort((a, b) => b[1] - a[1]).map(([k, n]) => '<div class="dv-bar"><span class="dv-bar-label">' + esc(k) + '</span>'
      + '<span class="dv-bar-track"><span class="dv-bar-fill" style="width:' + Math.round((n / max) * 100) + '%"></span></span><b>' + n + '</b></div>').join('') + '</div>'
    : '<p class="muted small">Nothing has registered yet.</p>';
  const log = dvRows('devices-log').slice(0, 8);
  $('dv-recent').innerHTML = log.length
    ? '<ul class="dv-timeline">' + log.map((tr) => {
      const td = dvCells(tr);
      return '<li><span class="dv-when">' + esc(dvText(td[0])) + '</span><span><b>' + esc(dvText(td[1])) + '</b> ' + esc(dvText(td[2])) + '</span></li>';
    }).join('') + '</ul>'
    : '<p class="muted small">Nothing recorded yet.</p>';

  // One line on each closed panel, so a section says how it is without opening it.
  dvSum('attention', attention.length ? attention.length + ' to look at' : 'All fine', attention.length ? 'amber' : 'ok');
  dvSum('kinds', machines.length + readers.length + ' in all');
  dvSum('recent', log.length ? dvText(dvCells(log[0])[2]) : '');
  dvSum('machines', machines.length + ' · ' + on + ' on now', on ? 'ok' : '');
  dvSum('terminals', terminals.length + ' licensed');
  dvSum('gomodes', dvRows('go-modes-list').length ? dvRows('go-modes-list').length + ' devices' : '');
  dvSum('readers', readers.length ? readers.length + (readers.length === 1 ? ' reader' : ' readers') + ' · ' + readersOn + ' connected' + (readers.some((r) => r.live) ? ' · live link' : '') : 'None yet', readers.length && readersOn ? 'ok' : readers.length ? 'bad' : '');
  const lanBad = document.querySelectorAll('#lan-list .pill.bad, #lan-list .pill.amber').length;
  dvSum('lan', lanBad ? lanBad + ' to look at' : dvText($('lan-list')) ? 'All reachable' : '', lanBad ? 'amber' : 'ok');
  const hw = document.querySelectorAll('#devices-health .hw-row').length;
  const hwWarn = document.querySelectorAll('#devices-health .hw-warn li').length;
  dvSum('health', hw ? hw + ' machines' + (hwWarn ? ' · ' + hwWarn + ' to look at' : ' · all fine') : '', hwWarn ? 'amber' : hw ? 'ok' : '');
  dvSum('installs', apps.length ? apps.length + ' installs' + (updating ? ' · ' + updating + ' updating' : ' · up to date') : '', updating ? 'amber' : apps.length ? 'ok' : '');
  dvSum('seats', dvText(($('seats-list') || {}).querySelector ? $('seats-list').querySelector('b, strong, p') : null).slice(0, 60));
  dvSum('licences', dvRows('licences-list').length ? dvRows('licences-list').length + ' apps' : '');
  dvSum('keys', dvRows('licence-keys-list').length ? dvRows('licence-keys-list').length + ' keys' : '');
  const ads = $('display-adverts-list') ? $('display-adverts-list').querySelectorAll('[data-advert], li, tr').length : 0;
  dvSum('adverts', ads ? ads + ' playing' : 'None yet');
  dvSum('log', log.length ? 'Last: ' + dvText(dvCells(log[0])[0]) : '');

  // Counts on the tabs.
  const count = (tab, n, tone) => {
    const el = page.querySelector('[data-count="' + tab + '"]');
    if (el) { el.textContent = n ? String(n) : ''; el.className = 'dv-tab-count' + (tone ? ' ' + tone : ''); }
  };
  count('overview', attention.length, 'amber');
  count('devices', machines.length + terminals.length);
  count('readers', readers.length, readers.length && readersOn < readers.length ? 'bad' : 'ok');
  count('network', hwWarn + lanBad, 'amber');
  count('apps', updating, 'amber');
}

/** Re-count whenever a section's contents change (debounced). */
function dvWatch() {
  const obs = new MutationObserver((list) => {
    if (list.every((m) => m.target.closest && (m.target.closest('#dv-kpis') || m.target.closest('[data-panel="attention"], [data-panel="kinds"], [data-panel="recent"]') || m.target.closest('.dv-tabs') || m.target.closest('summary')))) return;
    clearTimeout(dvState.timer);
    dvState.timer = setTimeout(dvRender, 250);
  });
  obs.observe(dvPage(), { childList: true, subtree: true });
}

function dvLive() {
  clearInterval(dvState.liveTimer);
  dvState.liveTimer = null;
  const box = $('dv-live');
  dvPage().classList.toggle('dv-is-live', !!(box && box.checked));
  if (!box || !box.checked) return;
  dvState.liveTimer = setInterval(() => {
    const page = dvPage();
    if (!page || page.hidden || document.hidden) return;
    if (typeof loadDevices === 'function') loadDevices().catch(() => {});
  }, 30 * 1000);
}

function initDevicesPage() {
  const page = dvPage();
  if (!page || dvState.bound) return;
  dvState.bound = true;
  dvLoad();
  page.querySelectorAll('[data-icon]').forEach((el) => { el.innerHTML = dvIcon(el.dataset.icon); });
  dvPanels().forEach((p) => {
    const id = p.dataset.panel;
    // Open as last left; the first time, Overview's "Needs a look" and the readers open, the rest closed.
    p.open = id in dvState.open ? !!dvState.open[id] : ['attention', 'kinds', 'recent', 'readers'].includes(id);
    p.addEventListener('toggle', () => {
      if (page.classList.contains('dv-finding')) return;
      dvState.open[id] = p.open;
      dvSave();
    });
  });
  page.querySelectorAll('.dv-tab-btn').forEach((b) => b.addEventListener('click', () => {
    if ($('dv-find').value) { $('dv-find').value = ''; dvFind(''); }
    dvShowTab(b.dataset.tab);
  }));
  page.addEventListener('click', (e) => {
    const go = e.target.closest('[data-dv-goto]');
    if (!go) return;
    $('dv-find').value = '';
    dvFind('');
    dvShowTab(go.dataset.dvGoto);
    page.querySelector('.dv-tabs').scrollIntoView({ behavior: 'smooth', block: 'start' });
  });
  const setAll = (open) => {
    const scope = page.classList.contains('dv-finding') ? page : page.querySelector('.dv-tab:not([hidden])');
    scope.querySelectorAll('.dv-panel:not([hidden]):not(.dv-miss)').forEach((p) => { p.open = open; });
  };
  $('dv-expand').addEventListener('click', () => setAll(true));
  $('dv-collapse').addEventListener('click', () => setAll(false));
  let findTimer = null;
  $('dv-find').addEventListener('input', (e) => { clearTimeout(findTimer); findTimer = setTimeout(() => dvFind(e.target.value), 150); });
  $('dv-live').addEventListener('change', dvLive);
  dvShowTab(dvState.tab);
  dvWatch();
  dvLive();
  dvRender();
}

document.addEventListener('DOMContentLoaded', initDevicesPage);
if (document.readyState !== 'loading') initDevicesPage();
