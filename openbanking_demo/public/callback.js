// The bank sends its answer after the # (or in the query when refused). It is
// taken out of the address bar, handed to our server once, and never shown.
'use strict';
(async () => {
  const answer = new URLSearchParams(location.hash.slice(1) || location.search.slice(1));
  if (location.search || location.hash) history.replaceState(null, '', location.pathname);
  if (!answer.has('code') && !answer.has('error')) return;
  const show = (r) => {
    document.getElementById('title').textContent = r.title;
    document.getElementById('text').textContent = r.text;
    const ref = document.getElementById('reference');
    ref.hidden = !r.reference;
    if (r.reference) ref.textContent = `Bank reference ${r.reference}, status ${r.status}`;
    // Linking a card takes a second approval at the bank.
    const next = document.getElementById('next');
    next.hidden = !r.next;
    if (r.next) next.href = r.next;
  };
  show({ title: 'Checking with the test bank…', text: 'Please keep this page open.' });
  try {
    const r = await fetch('/finish', { method: 'POST', body: answer });
    show(await r.json());
  } catch {
    show({ title: 'We could not check the payment', text: 'The connection was lost. This was a test, so no real money has moved.' });
  }
})();
