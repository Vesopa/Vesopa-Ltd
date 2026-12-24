/*
 * Settings > Test venue (2026-12-23): a copy of the venue for staff to train
 * in, from making one to starting again. src/demo_venue.js.
 *
 * It was a card at the bottom of the Staff page with three buttons, and the
 * owner could not find how to make one ("back office is not showing the
 * creation of proper flow of the existing venues test venue"). Now it is a
 * page that says what will be copied, makes it, and then says who can sign on,
 * where to practise and whether it is in step with the live venue.
 */
/* global $, api, esc, toast, confirmDialog, show, currentView, switchToSite, loadDemoVenue */

let testVenue = null;

const tvWhen = (v) => (v
  ? new Date(v).toLocaleString('en-GB', { day: 'numeric', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' })
  : '');

async function loadTestVenue() {
  const box = $('test-venue-body');
  if (!box) return;
  try {
    testVenue = await api('/demo/setup');
  } catch (e) {
    box.innerHTML = `<div class="card panel"><p>${esc(e.message)}</p>
      <button type="button" class="btn" data-tv="again">Try again</button></div>`;
    return;
  }
  drawTestVenue();
}

function drawTestVenue(busy = '') {
  const box = $('test-venue-body');
  if (!box || !testVenue) return;
  const { demo, is_demo: inside, live } = testVenue;
  box.innerHTML = demo ? tvReady(demo, inside, live, busy) : tvSetUp(live, busy);
}

const tvSteps = (steps) => `<ol class="tv-steps">${steps.map(([title, text]) =>
  `<li><b>${title}</b><span>${text}</span></li>`).join('')}</ol>`;

function tvSetUp(live, busy) {
  return `<div class="card panel tv-card">
    <h3>Set up a test venue</h3>
    <p class="muted" data-no-tr>${esc((live && live.name) || '')}</p>
    ${tvSteps([
      ['Your venue is copied', 'Products, prices, screens, tables, members and settings. Never your sales, gift cards, staff PINs or card machine.'],
      ['Staff sign on with a training PIN', 'Your training accounts come across. With none, a Trainee account is made for you.'],
      ['They practise, nothing is real', 'On a till, on Vesopa Go or here. No money moves and your own reports never change.'],
    ])}
    <div class="row gap">
      <button type="button" class="btn primary" data-tv="create"${busy ? ' disabled' : ''}>${busy ? 'Copying your venue…' : 'Create the test venue'}</button>
    </div>
    ${busy ? '<p class="muted small" role="status">This can take a minute. You can leave this page open.</p>' : ''}
  </div>`;
}

const TV_COUNTS = [['products', 'Products'], ['screens', 'Screens'], ['tables', 'Tables'], ['members', 'Members'], ['sales', 'Practice sales']];

function tvReady(demo, inside, live, busy) {
  const failed = !!demo.last_error;
  const status = busy ? '<span class="tv-pill">Copying…</span>'
    : failed ? '<span class="tv-pill bad">Last sync failed</span>'
      : '<span class="tv-pill good">Ready</span>';
  return `<div class="card panel tv-card">
    <div class="tv-head"><h3 data-no-tr>${esc(demo.name)}</h3>${status}</div>
    ${failed && !busy ? '<p class="tv-problem" role="alert">The last sync did not finish, so nothing was changed. Press Sync now to try again.</p>' : ''}
    <dl class="tv-counts">${TV_COUNTS.map(([k, name]) =>
      `<div><dt>${name}</dt><dd>${Number(demo.counts[k] || 0).toLocaleString('en-GB')}</dd></div>`).join('')}</dl>
    <p class="muted small">Last copied from your live venue: <span data-no-tr>${esc(tvWhen(demo.refreshed_at)) || '–'}</span></p>
    <div class="row gap">
      ${inside
        ? `<button type="button" class="btn primary" data-tv="open" data-office="${Number(live && live.id)}">Back to the live venue</button>`
        : `<button type="button" class="btn primary" data-tv="open" data-office="${Number(demo.id)}">Open the test venue</button>
           <button type="button" class="btn" data-tv="sync"${busy ? ' disabled' : ''}>${busy ? 'Copying your venue…' : 'Sync now'}</button>`}
    </div>
    <label class="tv-auto"><span><b>Sync every night</b>
      <small>At 4 in the morning, changes in your live venue are copied across. Practice sales stay. Anything changed inside the test venue is replaced.</small></span>
      <input type="checkbox" class="v2-switch" role="switch" data-tv="auto"${demo.auto ? ' checked' : ''}></label>
  </div>

  <div class="card panel tv-card">
    <h3>Who can sign on</h3>
    <p class="muted small">Only training accounts work in the test venue, so nobody's own PIN is copied.</p>
    ${demo.trainees.length
      ? `<ul class="tv-people">${demo.trainees.map((t) => `<li><span data-no-tr>${esc(t.name)}</span><span>PIN <b data-no-tr>${esc(t.pin)}</b></span></li>`).join('')}</ul>`
      : '<p>Nobody yet. Add a training account, then press Sync now.</p>'}
    ${inside ? '' : `<div class="row gap"><button type="button" class="btn" data-tv="staff">Add a training account</button></div>
      <p class="muted small">Add it on the Staff page, then come back and press Sync now.</p>`}
  </div>

  <div class="card panel tv-card">
    <h3>Where to practise</h3>
    ${tvSteps([
      ['On Vesopa Go', 'Settings, Switch venue, a manager\'s PIN, then choose the test venue. The same way brings it back.'],
      ['On a till', 'Sign on with a training PIN. The till moves to the test venue until they sign off.'],
    ])}
  </div>

  <div class="card panel tv-card">
    <h3>Start again</h3>
    <p class="muted small">Clears the practice sales, bills and orders for the next person. Products, screens and members stay. Nothing in your live venue is touched.</p>
    <div class="row gap"><button type="button" class="btn" data-tv="clear"${busy ? ' disabled' : ''}>Clear practice sales</button></div>
  </div>`;
}

async function tvCopy(done) {
  drawTestVenue('copying');
  try {
    await api('/demo/refresh', { method: 'POST' });
    toast(done);
  } catch (e) {
    toast(e.message, 'error');
  }
  await loadTestVenue();
  loadDemoVenue();
}

document.addEventListener('click', async (e) => {
  const b = e.target.closest && e.target.closest('button[data-tv]');
  if (!b || b.disabled) return;
  const what = b.dataset.tv;
  if (what === 'again') return loadTestVenue();
  if (what === 'create') return tvCopy('Your test venue is ready.');
  if (what === 'staff') return show('staff', { userInitiated: true });
  if (what === 'open') {
    b.disabled = true;
    try { await switchToSite(Number(b.dataset.office)); } catch (err) { toast(err.message, 'error'); b.disabled = false; }
    return;
  }
  if (what === 'sync') {
    if (await confirmDialog('Anything changed inside the test venue is replaced. Practice sales stay.',
      { title: 'Copy your live venue again?', confirmLabel: 'Sync now' })) await tvCopy('The test venue now matches your live venue.');
    return;
  }
  if (what === 'clear') {
    if (!await confirmDialog('Every practice sale, bill and order goes. This cannot be undone. Your live venue is not touched.',
      { title: 'Clear the practice sales?', confirmLabel: 'Clear them', danger: true })) return;
    b.disabled = true;
    try {
      await api('/demo/reset', { method: 'POST' });
      toast('The practice sales are gone.');
    } catch (err) { toast(err.message, 'error'); }
    await loadTestVenue();
  }
});

document.addEventListener('change', async (e) => {
  const box = e.target;
  if (!box || !box.dataset || box.dataset.tv !== 'auto') return;
  const on = box.checked;
  try {
    await api('/demo/settings', { method: 'PUT', body: JSON.stringify({ auto: on }) });
    if (testVenue && testVenue.demo) testVenue.demo.auto = on;
    toast(on ? 'It will sync every night.' : 'Nightly sync is off.');
  } catch (err) {
    box.checked = !on;
    toast(err.message, 'error');
  }
});
