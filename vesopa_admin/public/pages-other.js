// Audit log: search the changes on the page, or show only the ones that failed.
(() => {
  const tools = document.querySelector('.audit-tools');
  if (!tools) return;
  const box = tools.querySelector('input');
  const choices = [...tools.querySelectorAll('[data-show]')];
  const days = [...document.querySelectorAll('.audit-list tbody')].map((el) => ({
    el,
    name: el.querySelector('.day').textContent.toLowerCase(),
    rows: [...el.querySelectorAll('tr:not(.day)')].map((row) => ({ row, words: row.textContent.replace(/\s+/g, ' ').toLowerCase(), failed: row.hasAttribute('data-failed') })),
  }));
  const none = document.querySelector('.audit-none');
  let only = 'all';

  const sift = () => {
    const words = box.value.toLowerCase().split(/\s+/).filter(Boolean);
    let shown = 0;
    for (const day of days) {
      let here = 0;
      for (const r of day.rows) {
        const fits = (only === 'all' || r.failed) && words.every((w) => r.words.includes(w) || day.name.includes(w));
        r.row.hidden = !fits;
        if (fits) here += 1;
      }
      day.el.hidden = !here;
      shown += here;
    }
    none.hidden = shown > 0;
  };

  box.addEventListener('input', sift);
  tools.addEventListener('click', (e) => {
    const b = e.target.closest('[data-show]');
    if (!b) return;
    only = b.dataset.show;
    for (const c of choices) c.setAttribute('aria-pressed', String(c === b));
    sift();
  });
  tools.hidden = false;
  sift(); // a word kept in the box when coming back to the page
})();
