// admin.vesopa.com: the few things a page needs a script for.
document.documentElement.classList.add('js');

/* ---- The menu on a phone or an upright iPad ----
   Opens over the page; closed by its button, the dimmed page, Escape or Back
   to a wide window. While it is open the page behind it cannot be reached. */
(() => {
  const rail = document.getElementById('rail');
  if (!rail) return;
  const opener = document.querySelector('[data-toggle="rail"]');
  const page = document.getElementById('page');
  const small = window.matchMedia('(max-width: 900px)');
  const nav = rail.querySelector('nav');

  const set = (open) => {
    if (rail.classList.contains('open') === open) return;
    rail.classList.toggle('open', open);
    document.documentElement.classList.toggle('menu-open', open);
    opener.setAttribute('aria-expanded', String(open));
    page.inert = open;
    if (open) {
      rail.setAttribute('role', 'dialog');
      rail.setAttribute('aria-modal', 'true');
      rail.querySelector('[data-close="rail"]').focus({ preventScroll: true });
    } else {
      rail.removeAttribute('role');
      rail.removeAttribute('aria-modal');
      if (small.matches) opener.focus({ preventScroll: true });
    }
  };

  document.addEventListener('click', (e) => {
    if (e.target.closest('[data-toggle="rail"]')) set(!rail.classList.contains('open'));
    else if (e.target.closest('[data-close="rail"]')) set(false);
  });
  document.addEventListener('keydown', (e) => {
    if (!rail.classList.contains('open')) return;
    if (e.key === 'Escape') { e.preventDefault(); set(false); }
    if (e.key === 'Tab') {
      const stops = [...rail.querySelectorAll('a[href], button')].filter((el) => el.offsetParent);
      const first = stops[0];
      const last = stops[stops.length - 1];
      if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
      if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
    }
  });
  small.addEventListener('change', () => set(false));
  window.addEventListener('pageshow', (e) => { if (e.persisted) set(false); });

  // The page you are on is in sight, however far down the menu it is.
  const on = nav.querySelector('.on');
  if (on) {
    const below = on.offsetTop + on.offsetHeight - nav.offsetTop + 60 - nav.clientHeight;
    if (below > 0) nav.scrollTop = below;
  }
  // More above or below than is in sight: the list fades at that end.
  const more = () => {
    nav.classList.toggle('up', nav.scrollTop > 4);
    nav.classList.toggle('down', nav.scrollHeight - nav.clientHeight - nav.scrollTop > 4);
  };
  nav.addEventListener('scroll', more, { passive: true });
  window.addEventListener('resize', more);
  more();
})();

/* ---- Small boxes that open from a button (details.pop) ----
   Beside their button on a wide screen, up from the bottom on a phone. One at a
   time; closed by Escape or by pressing anywhere else. */
(() => {
  const phone = window.matchMedia('(max-width: 640px)');
  const rail = document.getElementById('rail');
  const box = (pop) => pop.querySelector(':scope > .pop-body, :scope > form');
  const place = (pop) => {
    const body = box(pop);
    if (!body) return;
    const read = body.scrollTop;
    body.classList.remove('tall');
    for (const side of ['left', 'top', 'maxHeight']) body.style[side] = '';
    if (!phone.matches) {
      const at = pop.querySelector('summary').getBoundingClientRect();
      const w = body.offsetWidth;
      const h = body.scrollHeight + 2; // and its border
      const wide = document.documentElement.clientWidth;
      const tall = window.innerHeight;
      // Lined up with the button's right edge, or its left edge where that would cover the menu.
      const edge = Math.max(0, rail ? rail.getBoundingClientRect().right : 0) + 12;
      const left = at.right - w < edge ? Math.max(edge, at.left) : at.right - w;
      // Under the button, or over it. Where neither has the room, it stands at the foot of the
      // window with all of it in sight; only one taller than the window scrolls.
      const top = h <= tall - at.bottom - 18 ? at.bottom + 6 : h <= at.top - 18 ? at.top - 6 - h : Math.max(12, tall - h - 12);
      body.style.left = `${Math.round(Math.max(12, Math.min(left, wide - w - 12)))}px`;
      body.style.top = `${Math.round(top)}px`;
      body.style.maxHeight = `${Math.round(tall - top - 12)}px`;
    }
    // Longer than it can show: its button stays in sight at the foot (admin.css).
    body.classList.toggle('tall', body.scrollHeight > body.clientHeight + 1);
    body.scrollTop = read;
  };
  const opened = () => document.querySelectorAll('details.pop[open]');
  // Two forms in one box: held together, so they stand one above the other.
  document.querySelectorAll('details.pop').forEach((pop) => {
    const forms = pop.querySelectorAll(':scope > form');
    if (forms.length < 2) return;
    const both = Object.assign(document.createElement('div'), { className: 'pop-body' });
    forms[0].before(both);
    both.append(...forms);
  });
  // Every box has the same way out at its top right.
  document.querySelectorAll('details.pop').forEach((pop) => {
    const body = box(pop);
    if (!body) return;
    const out = Object.assign(document.createElement('span'), { className: 'pop-x' });
    out.innerHTML = '<button type="button" data-close="pop" aria-label="Close"><svg class="icon" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M6 6l12 12M18 6 6 18"/></svg></button>';
    body.prepend(out);
    const name = body.querySelector('b');
    if (name) (name.parentElement.matches('div:not(.pop-body)') ? name.parentElement : name).classList.add('pop-first');
  });
  document.addEventListener('toggle', (e) => {
    const pop = e.target;
    if (!(pop instanceof HTMLElement) || !pop.matches('details.pop')) return;
    if (!pop.open) { const body = box(pop); if (body) { body.removeAttribute('style'); body.classList.remove('tall'); } return; }
    for (const other of opened()) if (other !== pop) other.open = false;
    place(pop);
  }, true);
  const again = () => opened().forEach(place);
  window.addEventListener('resize', again);
  window.addEventListener('scroll', (e) => { if (!(e.target instanceof Element && e.target.closest('details.pop'))) again(); }, true);
  document.addEventListener('keydown', (e) => {
    if (e.key !== 'Escape') return;
    for (const pop of opened()) { pop.open = false; pop.querySelector('summary').focus(); }
  });
  document.addEventListener('click', (e) => {
    const shut = e.target.closest('[data-close="pop"]');
    if (shut) { const pop = shut.closest('details.pop'); pop.open = false; pop.querySelector('summary').focus(); return; }
    for (const pop of opened()) if (!pop.contains(e.target)) pop.open = false;
  });
  // Tabbing on past its last button leaves the box, so it shuts. (A press on its own words
  // gives focus to the page round it, which is not leaving.)
  document.addEventListener('focusin', (e) => {
    for (const pop of opened()) if (!pop.contains(e.target) && !e.target.contains(pop)) pop.open = false;
  });
})();

/* ---- A choice that is sent as soon as it is made (select[data-submit]) ----
   It asks first, with data-ask="The question, with {choice} in it?", and goes back
   to what it was on No. Going through the list with the keyboard sends nothing:
   Enter, or leaving the field, does. */
(() => {
  let key = { at: -1000 };
  const saved = (s) => [...s.options].find((o) => o.defaultSelected) || s.options[0];
  const hint = (s, on) => {
    let note = s.parentElement.querySelector('.press-enter');
    if (on && !note) { note = Object.assign(document.createElement('small'), { className: 'press-enter', textContent: 'Enter to change it' }); note.setAttribute('role', 'status'); s.after(note); }
    if (!on && note) note.remove();
  };
  const send = (s) => {
    delete s.dataset.waiting;
    hint(s, false);
    const now = s.selectedOptions[0];
    if (!now || now === saved(s)) return;
    if (s.dataset.ask && !window.confirm(s.dataset.ask.replace('{choice}', now.textContent.trim()))) { saved(s).selected = true; return; }
    s.form.requestSubmit();
  };
  document.addEventListener('keydown', (e) => {
    if (!e.target.matches || !e.target.matches('select[data-submit]')) return;
    if (e.key === 'Enter' && e.target.dataset.waiting) { e.preventDefault(); send(e.target); return; }
    key = { at: e.key === 'Enter' ? -1000 : e.timeStamp };
  }, true);
  document.addEventListener('change', (e) => {
    const s = e.target;
    if (!s.matches('select[data-submit]')) return;
    // The browser changes the choice within the key press itself; one picked from an open list comes later.
    if (e.timeStamp - key.at < 150) { s.dataset.waiting = '1'; hint(s, s.selectedOptions[0] !== saved(s)); return; }
    send(s);
  });
  document.addEventListener('focusout', (e) => {
    // Going to another window is not leaving the field.
    if (e.target.matches('select[data-submit][data-waiting]') && document.hasFocus()) send(e.target);
  });
})();

document.addEventListener('click', (e) => {
  // Asks first: data-confirm="The question?" on a button.
  const c = e.target.closest('[data-confirm]');
  if (c && !window.confirm(c.dataset.confirm)) e.preventDefault();

  // data-copy="id of what to copy" on a button.
  const copy = e.target.closest('[data-copy]');
  if (copy) {
    const from = document.getElementById(copy.dataset.copy);
    const said = copy.textContent;
    const done = (word) => { copy.textContent = word; setTimeout(() => { copy.textContent = said; }, 1600); };
    const pick = () => { const r = document.createRange(); r.selectNodeContents(from); const s = window.getSelection(); s.removeAllRanges(); s.addRange(r); done('Selected'); };
    if (navigator.clipboard) navigator.clipboard.writeText(from.textContent.trim()).then(() => done('Copied'), pick);
    else pick();
  }
});

document.addEventListener('change', (e) => {
  const all = e.target.closest('[data-all]');
  if (all) for (const box of (all.form || document).querySelectorAll(`input[name="${all.dataset.all}"]`)) box.checked = all.checked;
  // "Every app" and single apps are either-or.
  if (e.target.name === 'apps') {
    const set = e.target.closest('fieldset');
    if (!set) return;
    if (e.target.value === '*' && e.target.checked) for (const b of set.querySelectorAll('input[name="apps"]:not([value="*"])')) b.checked = false;
    if (e.target.value !== '*' && e.target.checked) { const every = set.querySelector('input[value="*"]'); if (every) every.checked = false; }
  }
});

/* ---- Find a venue: the box in the top bar of every page ----
   Its list is fetched when the box is first used, already in the order it is shown
   in (starred, in use, not active, not activated). Arrows and Enter, or a press,
   open a venue; Enter opens the only match, or shows every match on the Venues page. */
const plainText = (s) => String(s).normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
(() => {
  const form = document.querySelector('form[data-finder]');
  if (!form) return;
  const input = form.elements.q;
  const list = Object.assign(document.createElement('ul'), { id: 'finder', className: 'finder', hidden: true });
  list.setAttribute('role', 'listbox');
  list.setAttribute('aria-label', 'Venues');
  form.append(list);
  for (const [k, v] of [['role', 'combobox'], ['aria-autocomplete', 'list'], ['aria-controls', 'finder'], ['aria-expanded', 'false']]) input.setAttribute(k, v);
  const WORDS = { not_active: 'Not active', paused: 'Paused', not_activated: 'Not activated' };
  const MOST = 6; // with "See all" under them in sight, on a phone too
  let venues = null;
  let asking = null;
  let found = [];
  let at = -1;

  const open = (v) => { window.location.assign(`/venues/${v.id}`); };
  const hide = () => { list.hidden = true; at = -1; input.setAttribute('aria-expanded', 'false'); input.removeAttribute('aria-activedescendant'); };
  const mark = (n) => {
    const rows = [...list.children];
    at = n < 0 ? rows.length - 1 : n % rows.length;
    rows.forEach((li, i) => li.setAttribute('aria-selected', String(i === at)));
    input.setAttribute('aria-activedescendant', rows[at].id);
    rows[at].scrollIntoView({ block: 'nearest' });
  };
  const row = (i, words, act) => {
    const li = Object.assign(document.createElement('li'), { id: `finder-${i}` });
    li.setAttribute('role', 'option');
    li.setAttribute('aria-selected', 'false');
    for (const [tag, text] of words) if (text) li.append(Object.assign(document.createElement(tag), { textContent: text }));
    li.addEventListener('click', act);
    return li;
  };
  const draw = () => {
    const q = plainText(input.value).split(/\s+/).filter(Boolean);
    if (!venues || !q.length || document.activeElement !== input) return hide();
    const has = (text) => q.every((w) => plainText(text).includes(w));
    // A name with those words in it goes before an email address or a number that has them.
    found = venues.filter((v) => has(`${v.name} ${v.email} ${v.id}`)).sort((a, b) => has(b.name) - has(a.name));
    const rows = found.slice(0, MOST).map((v, i) => row(i, [['b', v.name], ['span', WORDS[v.group]], ['small', `${v.email || ''} · ${v.id}`]], () => open(v)));
    if (found.length > MOST) rows.push(row(MOST, [['b', `See all ${found.length}`]], () => form.requestSubmit()));
    hide();
    if (rows.length) list.replaceChildren(...rows);
    else list.replaceChildren(Object.assign(document.createElement('li'), { className: 'none', textContent: 'No venue matches' }));
    list.scrollTop = 0;
    list.hidden = false;
    input.setAttribute('aria-expanded', String(rows.length > 0));
  };
  const load = () => {
    asking = asking || fetch(form.dataset.finder, { headers: { Accept: 'application/json' } })
      .then((r) => (r.ok ? r.json() : Promise.reject(new Error(r.status))))
      .then((d) => { venues = d.venues; draw(); })
      .catch(() => { asking = null; }); // the box still searches, with Enter
  };
  /** The one venue meant: the only match, or the one whose number or name was typed in full. */
  const clear = () => {
    if (list.hidden || !found.length) return null;
    const typed = plainText(input.value).trim();
    const exact = found.filter((v) => String(v.id) === typed || plainText(v.name) === typed || plainText(v.email) === typed);
    return found.length === 1 ? found[0] : exact.length === 1 ? exact[0] : null;
  };
  input.addEventListener('focus', load);
  input.addEventListener('input', () => { load(); draw(); });
  input.addEventListener('blur', hide);
  // A press on the list keeps the box in use, so the press lands.
  list.addEventListener('mousedown', (e) => e.preventDefault());
  input.addEventListener('keydown', (e) => {
    if (e.isComposing || list.hidden) return;
    const rows = list.querySelectorAll('[role="option"]').length;
    if (e.key === 'Escape') { e.preventDefault(); hide(); }
    if (!rows) return;
    if (e.key === 'ArrowDown') { e.preventDefault(); mark(at + 1); }
    if (e.key === 'ArrowUp') { e.preventDefault(); mark(at < 0 ? -1 : at - 1); }
    if (e.key === 'Enter') {
      const one = at < 0 ? clear() : null;
      if (at >= 0) { e.preventDefault(); list.children[at].click(); } else if (one) { e.preventDefault(); open(one); }
    }
  });
})();

/* ---- Venues: the list follows what is typed ----
   The page itself, asked again with what was typed; the parts marked data-live are put
   in place of the ones on show. Ticks go with the rows they were on. */
(() => {
  const form = document.querySelector('form[data-typing]');
  if (!form) return;
  const input = form.elements.q;
  const from = new URLSearchParams(window.location.search);
  from.delete('q');
  const empty = `${form.getAttribute('action')}${String(from) ? `?${from}` : ''}`;
  let wait = 0;
  let asking = null;
  const ask = async () => {
    const q = input.value.trim();
    const to = q ? `${form.getAttribute('action')}?q=${encodeURIComponent(q)}` : empty;
    if (asking) asking.abort();
    asking = new AbortController();
    try {
      const res = await fetch(to, { headers: { 'X-Typing': '1' }, signal: asking.signal });
      if (!res.ok || res.redirected) return;
      const page = new DOMParser().parseFromString(await res.text(), 'text/html');
      for (const old of document.querySelectorAll('[data-live]')) {
        const now = page.getElementById(old.id);
        if (now) old.replaceWith(now);
      }
      window.history.replaceState(null, '', to);
    } catch { /* typed on, or offline: what is on show stays, and Enter still asks */ }
  };
  input.addEventListener('input', () => { clearTimeout(wait); wait = setTimeout(ask, 140); });
})();

// The star that keeps a venue at the top: it fills at once; the list is in its new order next time.
document.addEventListener('click', async (e) => {
  const star = e.target.closest('button.star');
  if (!star || !star.form) return;
  e.preventDefault();
  const on = star.value === '1';
  try {
    const body = new URLSearchParams({ on: star.value, _csrf: star.form.elements._csrf.value });
    const res = await fetch(star.getAttribute('formaction'), { method: 'POST', headers: { Accept: 'application/json' }, body });
    if (!res.ok || res.redirected) throw new Error(res.status);
    star.setAttribute('aria-pressed', String(on));
    star.value = on ? '0' : '1';
  } catch { star.form.requestSubmit(star); }
});

// Versions: the date and time box only for "Install at a time" (2026-10-20).
document.querySelectorAll('[data-when]').forEach((s) => {
  const at = s.parentElement.querySelector('input[name=when_at]');
  if (!at) return;
  const force = s.closest('form') && s.closest('form').querySelector('[data-force]');
  const sync = () => {
    at.hidden = s.value !== 'at';
    at.required = s.value === 'at';
    if (force) force.hidden = s.value === 'ask';
  };
  s.addEventListener('change', sync);
  sync();
});

// Fleet: the version list shows only the chosen app's versions.
document.querySelectorAll('.batch select[name=app]').forEach((appSel) => {
  const choice = appSel.form.querySelector('select[name=choice]');
  const when = appSel.form.querySelector('select[name=when]');
  const at = appSel.form.querySelector('input[name=when_at]');
  const sync = () => {
    for (const o of choice.options) if (o.dataset.app) o.hidden = o.dataset.app !== appSel.value;
    if (choice.selectedOptions[0] && choice.selectedOptions[0].hidden) choice.value = 'follow';
    if (at) at.hidden = when.value !== 'at';
  };
  appSel.addEventListener('change', sync);
  when.addEventListener('change', sync);
  sync();
});
