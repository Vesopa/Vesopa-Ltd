/* Vesopa Readers: the live log, reading and writing a card, and the firmware upload. */
(() => {
  const $ = (id) => document.getElementById(id);
  const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

  async function ask(path, { method = 'GET', csrf, body, raw, headers } = {}) {
    const res = await fetch(path, {
      method,
      headers: { Accept: 'application/json', ...(csrf ? { 'X-CSRF-Token': csrf } : {}), ...(body ? { 'Content-Type': 'application/json' } : {}), ...headers },
      body: raw || (body ? JSON.stringify(body) : undefined),
      signal: AbortSignal.timeout(raw ? 120000 : 10000),
    });
    let data = null;
    try { data = await res.json(); } catch { /* a page, not JSON: signed out */ }
    if (!res.ok || !data) throw Object.assign(new Error((data && data.error) || 'That did not work. Reload the page and try again.'), { status: res.status });
    return data;
  }

  // ---- A new firmware version ------------------------------------------------
  const upload = $('reader-firmware');
  if (upload) {
    const say = (text, bad) => { $('fw-say').textContent = text; $('fw-say').classList.toggle('bad', !!bad); };
    $('fw-send').addEventListener('click', async () => {
      const bin = $('fw-bin').files[0];
      const json = $('fw-json').files[0];
      if (!bin || !json) return say('Choose both files first.', true);
      $('fw-send').disabled = true;
      say('Uploading…');
      try {
        const text = JSON.stringify(JSON.parse(await json.text()));
        const packed = btoa(String.fromCharCode(...new TextEncoder().encode(text))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
        const out = await ask('/readers/firmware', { method: 'POST', csrf: upload.dataset.csrf, raw: await bin.arrayBuffer(), headers: { 'Content-Type': 'application/octet-stream', 'X-Reader-Release': packed } });
        say(`Version ${out.firmware.version} is here and its signature is right. Open a reader and press Update, or update all.`);
        setTimeout(() => window.location.reload(), 1800);
      } catch (e) {
        say(e instanceof SyntaxError ? 'The second file is not a release\'s .json.' : e.message, true);
        $('fw-send').disabled = false;
      }
    });
  }

  // ---- One reader --------------------------------------------------------------
  const log = $('reader-log');
  if (!log) return;
  const base = `/readers/${encodeURIComponent(log.dataset.reader)}`;
  const KINDS = { apple: 'Apple Wallet card', google: 'Google Wallet card', written: 'Written NFC card', card: 'NFC card or tag', secure: 'Secure tag', phone: 'Phone, no card of ours', bank: 'Bank card (test)', write: 'Card written', none: 'Nothing readable' };
  const OUTCOMES = { ok: ['green', 'Known'], approved: ['green', 'Approved (test)'], read: ['grey', 'Read'], unknown: ['amber', 'Not known'], refused: ['red', 'Refused'], error: ['red', 'Did not work'], declined: ['red', 'Declined'] };
  const el = (tag, className, text) => { const x = document.createElement(tag); if (className) x.className = className; if (text != null) x.textContent = text; return x; };
  const time = (iso) => new Date(iso).toLocaleTimeString('en-GB');

  let seq = 0;
  let lines = [];
  let firmware = $('reader-fw').textContent;
  function drawReads(reads) {
    if (!reads.length) return;
    if ($('reader-none')) $('reader-none').remove();
    $('reader-reads').replaceChildren(...reads.map((x) => {
      const row = el('tr');
      const card = el('td', 'name');
      card.append(el('b', '', KINDS[x.kind] || x.kind), ` ${x.card || ''}`, el('small', 'muted block', x.message || ''));
      const how = OUTCOMES[x.outcome] || ['grey', x.outcome];
      const result = el('td');
      result.dataset.label = 'Result';
      result.append(el('span', `state ${how[0]}`, how[1]));
      const at = el('td', 'nowrap', time(x.at));
      at.dataset.label = 'When';
      row.append(card, result, at);
      return row;
    }));
  }
  async function refresh() {
    const data = await ask(`${base}/live?after=${seq}`);
    if (data.seq < seq) lines = [];  // the server started again
    seq = data.seq;
    const atEnd = log.scrollTop + log.clientHeight >= log.scrollHeight - 8;
    lines = lines.concat(data.logs).slice(-400);
    if (lines.length) log.textContent = lines.map((l) => `${time(l.at)}  ${l.line}`).join('\n');
    if (atEnd) log.scrollTop = log.scrollHeight;
    const r = data.reader;
    $('reader-state').textContent = r.online ? 'Online' : 'Offline';
    $('reader-state').classList.toggle('green', r.online);
    $('reader-count').textContent = r.read_count;
    drawReads(data.reads);
    others(r.waiting || []);
    const u = r.update;
    if (u.state === 'wanted' || u.state === 'sent') $('reader-update').textContent = `Updating to ${u.version}. It takes about a minute: keep the reader plugged in.`;
    // A new version is running, or the update ended: the page's buttons follow.
    if (r.fw && r.fw !== firmware) { firmware = r.fw; if (!running) window.location.reload(); }
  }
  let running = null;   // the job this page started, from the moment its button is pressed
  let waiting = [];     // jobs on this reader started somewhere else (Vesopa Go, the back office)
  let others = () => {};
  (async () => {
    for (;;) {
      if (!document.hidden) try { await refresh(); } catch { /* the next round tries again */ }
      await wait(3000);
    }
  })();

  const work = $('reader-work');
  if (!work) return;
  const csrf = work.dataset.csrf;
  const say = (text, bad) => { $('reader-say').textContent = text; $('reader-say').classList.toggle('bad', !!bad); };
  const button = (name) => work.querySelector(`[data-do="${name}"]`);
  const busy = (on) => {
    for (const b of work.querySelectorAll('button')) if (b.dataset.do !== 'cancel') b.disabled = on;
    button('cancel').hidden = !on && !waiting.length;
  };
  others = (jobs) => {
    waiting = jobs.map((j) => j.id).filter((id) => !running || id !== running.id);
    if (running) return;
    button('cancel').hidden = !waiting.length;
    if (waiting.length) say('This reader is waiting for a card, started somewhere else.');
    else if ($('reader-say').textContent.startsWith('This reader is waiting')) say('');
  };
  const inWords = (job) => {
    const r = job.result || {};
    const c = r.card || {};
    if (r.status === 'cancelled') return 'Cancelled.';
    if (r.status === 'timeout') return 'No card was held on the reader in time.';
    if (r.message) return r.message;
    if (c.phone) return 'A phone, but it did not send a membership card. Is the card in its Wallet, and the phone unlocked?';
    if (c.uid) return `An NFC card (${c.uid}) with no Vesopa membership on it.`;
    return r.status || 'No answer.';
  };

  /** Starts something on the reader, and says how it went. */
  async function run(start, prompt) {
    if (running) return;
    const mine = running = { id: null, cancelled: false };
    busy(true);
    say(prompt);
    try {
      const { job } = await start();
      mine.id = job.id;
      if (mine.cancelled) return void letGo(job.id);  // Cancel was quicker than the server
      const until = Date.now() + 75 * 1000;
      while (Date.now() < until && !mine.cancelled) {
        await wait(700);
        if (mine.cancelled) return;
        let now;
        try { ({ job: now } = await ask(`${base}/jobs/${encodeURIComponent(job.id)}`)); } catch (e) {
          if (e.status === 404) throw e;
          continue;  // a moment without the network: the reader is still waiting, so ask again
        }
        if (mine.cancelled) return;
        if (now.state !== 'done') continue;
        const r = now.result || {};
        return say(inWords(now), ['error', 'timeout'].includes(r.status) || r.outcome === 'refused');
      }
      if (!mine.cancelled) say('The reader did not answer in time.', true);
    } catch (e) {
      if (!mine.cancelled) say(e.message, true);
    } finally {
      if (running === mine) { running = null; busy(false); }
    }
  }
  const post = (path, body) => ask(`${base}${path}`, { method: 'POST', csrf, body: body || {} });
  /** Tells the server a job is off, again if the network drops it. */
  async function letGo(id) {
    for (let i = 0; i < 6; i++) {
      try { return void await post(`/jobs/${encodeURIComponent(id)}/cancel`); } catch (e) {
        if (e.status === 404) return;
        await wait(500 * (i + 1));
      }
    }
    say('The server could not be reached to cancel. The reader stops by itself after a minute.', true);
  }

  button('read').addEventListener('click', () => run(() => post('/jobs'), 'Hold the phone or the card on the reader now…'));
  // Cancel answers at once; the reader hears of it behind the scenes.
  button('cancel').addEventListener('click', () => {
    const ids = [...waiting];
    if (running) {
      running.cancelled = true;
      if (running.id) ids.push(running.id);
      running = null;
    }
    waiting = [];
    busy(false);
    say('Cancelled.');
    ids.forEach(letGo);
  });
  if (!work.dataset.write) return;
  const replace = () => $('reader-replace').checked;
  button('wipe').addEventListener('click', () => {
    if (window.confirm('Wipe the next card held on the reader? Whoever it belongs to can no longer use it.')) run(() => post('/write', { erase: true, replace: replace() }), 'Hold the card to wipe flat on the reader…');
  });

  let asked = 0;
  $('reader-find').addEventListener('input', async () => {
    const mine = ++asked;
    await wait(250);
    const q = $('reader-find').value.trim();
    if (mine !== asked) return;
    if (q.length < 2) return $('reader-members').replaceChildren();
    try {
      const { members } = await ask(`${base}/members?q=${encodeURIComponent(q)}`);
      if (mine !== asked) return;
      $('reader-members').replaceChildren(...(members.length ? members.map((m) => {
        const li = el('li');
        const row = el('div', 'row-in');
        const who = el('span', 't', m.name || 'No name');
        who.append(el('small', 'muted block', [m.card, m.venue].filter(Boolean).join(' · ')));
        const write = el('button', 'btn small', 'Write to a card');
        write.type = 'button';
        write.addEventListener('click', () => run(() => post('/write', { holder_id: m.id, office: m.office, name: m.name, replace: replace() }), `Hold the card for ${m.name} flat and still on the reader…`));
        row.append(who, write);
        li.append(row);
        return li;
      }) : [el('li', 'muted pad', 'Nobody by that name or number.')]));
    } catch (e) { say(e.message, true); }
  });
})();
