/* The server page: live figures every ten seconds, and the small charts. */
(() => {
  const tiles = document.getElementById('server-tiles');
  if (!tiles) return;
  const minutes = tiles.dataset.minutes;

  /** The area, the line, and a dashed line at the alert level where there is one. */
  function line(values, max, level) {
    if (values.length < 2) return '';
    const top = max || Math.max(...values, 1);
    const y = (v) => (46 - (Math.min(v, top) / top) * 44).toFixed(1);
    const points = values.map((v, i) => `${((i / (values.length - 1)) * 240).toFixed(1)},${y(v)}`).join(' ');
    return `<polygon class="area" points="0,48 ${points} 240,48"/>${
      level ? `<line class="level" x1="0" x2="240" y1="${y(level)}" y2="${y(level)}" vector-effect="non-scaling-stroke"/>` : ''
    }<polyline class="trace" points="${points}" vector-effect="non-scaling-stroke"/>`;
  }

  const speed = (bytes) => `${(bytes / 1048576).toFixed(2)} MB/s`;
  const say = (hook, text) => { const el = tiles.querySelector(hook); if (el) el.textContent = text; };

  /** When the chart starts: "since 18:41", or "since 18:41 yesterday". */
  function since(at) {
    const then = new Date(at);
    const time = then.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
    return `since ${time}${then.toDateString() === new Date().toDateString() ? '' : ' yesterday'}`;
  }

  function draw(points) {
    const chart = (name, values, max, words) => {
      const svg = tiles.querySelector(`[data-chart="${name}"]`);
      if (!svg) return;
      svg.innerHTML = line(values, max, Number(svg.dataset.level) || 0);
      if (values.length < 2) return;
      // A chart with no fixed top is as tall as its highest reading.
      say(`[data-${max ? 'peak' : 'top'}="${name}"]`, `highest ${words(Math.max(...values))}`);
    };
    const percent = (n) => `${n}%`;
    chart('cpu', points.map((p) => p.cpu), 100, percent);
    chart('memory', points.map((p) => p.memory), 100, percent);
    chart('disk', points.filter((p) => p.disk != null).map((p) => p.disk), 100, percent);
    chart('net', points.map((p) => p.rx + p.tx), 0, speed);
    if (points.length > 1) for (const el of tiles.querySelectorAll('[data-from]')) el.textContent = since(points[0].at);
  }

  function setText(name, text) {
    const el = tiles.querySelector(`[data-live="${name}"]`);
    if (el) el.textContent = text;
  }

  /** The amber dot on a tile whose figure has reached its alert level. */
  function warn(name, value) {
    const svg = tiles.querySelector(`[data-chart="${name}"]`);
    if (svg && value != null) svg.closest('.tile').classList.toggle('warn', value >= Number(svg.dataset.level));
  }

  async function refresh() {
    try {
      const res = await fetch(`/server/live?minutes=${encodeURIComponent(minutes)}`, { headers: { Accept: 'application/json' } });
      if (!res.ok) return;
      const s = await res.json();
      if (s.latest) {
        setText('cpu', `${s.latest.cpu}%`);
        setText('memory', `${s.latest.memory}%`);
        if (s.latest.disk != null) setText('disk', `${s.latest.disk}%`);
        setText('net', speed(s.latest.rx + s.latest.tx));
        for (const name of ['cpu', 'memory', 'disk']) warn(name, s.latest[name]);
      }
      draw(s.points);
      const box = document.getElementById('server-alerts');
      const said = [...box.children].map((el) => el.textContent).join('\n');
      if (said !== s.alerts.join('\n')) box.replaceChildren(...s.alerts.map((text) => {
        const div = document.createElement('div');
        div.className = 'flash bad';
        div.textContent = text;
        return div;
      }));
    } catch {
      // The next round tries again.
    }
  }

  const filter = document.getElementById('server-filter');
  filter.addEventListener('input', () => {
    const needle = filter.value.toLowerCase();
    let left = 0;
    const rows = document.querySelectorAll('#server-processes tr[data-name]');
    for (const row of rows) {
      row.hidden = !row.dataset.name.toLowerCase().includes(needle);
      if (!row.hidden) left += 1;
    }
    document.getElementById('server-none').hidden = left > 0 || !rows.length;
  });

  refresh();
  setInterval(refresh, 10000);
})();
