/**
 * A receipt the customer can open from its QR code (owner, 2026-12-10:
 * "publicly access QR for that receipt").
 *
 *   GET /r/:token        a small page with the receipt drawn (pdf.js), Download and Share
 *   GET /r/:token.pdf    the receipt itself, the till's own (src/receipt_pdf.js)
 *
 * The token is the order's id and a signature, `<id>.<sig>`: the first 16 bytes
 * of HMAC-SHA256(id) under the server's secret, base64url. Nothing to store, and
 * no way to reach any other receipt: change one character and it is "not found".
 * No sign-in, by design: it is the customer's own receipt.
 */
const crypto = require('crypto');
const express = require('express');
const { receiptPdf, loadBranding } = require('./receipt_pdf');
const receiptStatus = require('./receipt_status');

const sig = (id, secret) => crypto.createHmac('sha256', String(secret)).update(`receipt:${id}`).digest().subarray(0, 16).toString('base64url');

/**
 * A venue's own receipt-link key, for its tills (2026-12-10: the till prints
 * the same "Scan for your receipt" QR, offline too). A till signs with it;
 * the server works it out again from the secret, so nothing is stored, and a
 * key only ever signs that venue's receipts.
 */
const officeKey = (office, secret) => crypto.createHmac('sha256', String(secret)).update(`receipt-key:${String(office || '').toLowerCase()}`).digest().toString('base64url');
const officeSig = (id, office, secret) => crypto.createHmac('sha256', Buffer.from(officeKey(office, secret), 'base64url')).update(`receipt:${id}`).digest().subarray(0, 16).toString('base64url');
const same = (a, b) => { const x = Buffer.from(a); const y = Buffer.from(b); return x.length === y.length && crypto.timingSafeEqual(x, y); };

/** The public token for one order. */
const receiptToken = (id, secret) => `${id}.${sig(id, secret)}`;

/** The id and signature inside a token of the right shape, or null. */
function parseToken(token) {
  const m = /^([0-9a-fA-F-]{8,64})\.([A-Za-z0-9_-]{22})$/.exec(String(token || ''));
  return m ? { id: m[1], sig: m[2] } : null;
}

/** The order id inside a token signed by the server, or null. (A till's: see tokenHolds.) */
function readToken(token, secret) {
  const t = parseToken(token);
  return t && same(sig(t.id, secret), t.sig) ? t.id : null;
}

/** Does this signature hold for this order: the server's, or its venue's till's? */
const tokenHolds = (t, office, secret) => same(sig(t.id, secret), t.sig) || same(officeSig(t.id, office, secret), t.sig);

/** The full public address of a receipt, for its QR. */
const receiptUrl = (req, id, secret) => {
  const host = req.get('host');
  const local = /^(localhost|127\.0\.0\.1)(:\d+)?$/.test(host || '');
  return `${local ? req.protocol : 'https'}://${host}/r/${receiptToken(id, secret)}`;
};

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

async function readReceipt(pool, id) {
  const [[order]] = await pool.query('SELECT * FROM epos_orders WHERE id = ? AND closed_at IS NOT NULL', [id]);
  if (!order) return null;
  const [lines] = await pool.query(
    `SELECT name, quantity, unit_price_minor, tax_percentage, note, is_modifier, discount_minor, promotion_name
       FROM epos_order_lines WHERE order_id = ? ORDER BY line_no`, [id]);
  const [payments] = await pool.query(
    `SELECT method, amount_minor, taken_at, reference, entry_mode, gratuity_minor, cash_breakdown
       FROM epos_payments WHERE order_id = ?`, [id]);
  let status = null;
  try { status = (await receiptStatus.statusFor(pool, order.email, [order])).get(order.id); } catch { /* shown without */ }
  const [[office]] = await pool.query('SELECT name FROM offices WHERE contact_email = ? LIMIT 1', [order.email]).catch(() => [[null]]);
  return { r: { order, lines, payments, status }, venue: (office && office.name) || '' };
}

function publicReceiptRoutes({ pool, secret }) {
  const router = express.Router();
  const notFound = (res) => res.status(404).type('html').send(
    '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Receipt not found</title>' +
    '<body style="font-family:system-ui,sans-serif;padding:32px;text-align:center;color:#0B0E0A;background:#F2EFE6"><h1 style="font-size:20px">Receipt not found</h1><p>Check the QR code on your receipt and try again.</p></body>');

  router.get('/r/:token.pdf', async (req, res, next) => {
    try {
      const t = parseToken(req.params.token);
      const got = t && (await readReceipt(pool, t.id));
      if (!got || !tokenHolds(t, got.r.order.email, secret)) return notFound(res);
      const id = t.id;
      const branding = await loadBranding(pool, got.r.order.email);
      const pdf = await receiptPdf(got.r, got.venue, { branding, reprint: false, receiptUrl: receiptUrl(req, id, secret) });
      res.set({
        'Content-Type': 'application/pdf',
        'Content-Disposition': `${req.query.save ? 'attachment' : 'inline'}; filename="receipt-${id.replace(/-/g, '').slice(0, 8).toUpperCase()}.pdf"`,
        'Cache-Control': 'private, max-age=300',
        'X-Robots-Tag': 'noindex, nofollow',
      });
      res.end(pdf);
    } catch (e) { next(e); }
  });

  router.get('/r/:token', async (req, res, next) => {
    try {
      const t = parseToken(req.params.token);
      const got = t && (await readReceipt(pool, t.id));
      if (!got || !tokenHolds(t, got.r.order.email, secret)) return notFound(res);
      const id = t.id;
      const branding = await loadBranding(pool, got.r.order.email);
      const venue = branding.venue_name || got.venue || 'Your receipt';
      const number = id.replace(/-/g, '').slice(0, 8).toUpperCase();
      const pdf = `/r/${encodeURIComponent(req.params.token)}.pdf`;
      res.set({ 'Cache-Control': 'private, max-age=300', 'X-Robots-Tag': 'noindex, nofollow' });
      res.type('html').send(`<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex,nofollow">
<title>Receipt ${esc(number)} · ${esc(venue)}</title>
<style>
  :root { color-scheme: light; }
  * { box-sizing: border-box; }
  body { margin: 0; font-family: system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif; background: #F2EFE6; color: #0B0E0A; }
  header { padding: 18px 16px 8px; text-align: center; }
  header h1 { margin: 0; font-size: 18px; }
  header p { margin: 4px 0 0; color: #5A5F55; font-size: 13px; }
  main { display: flex; justify-content: center; padding: 12px 8px 120px; }
  #paper { width: min(380px, 100%); min-height: 420px; background: #fff; box-shadow: 0 1px 2px rgba(0,0,0,.08), 0 6px 18px rgba(0,0,0,.12); display: flex; align-items: center; justify-content: center; }
  #paper canvas { display: block; width: 100%; height: auto; }
  #paper p { color: #5A5F55; font-size: 14px; }
  nav { position: fixed; left: 0; right: 0; bottom: 0; display: flex; gap: 8px; padding: 12px 16px calc(12px + env(safe-area-inset-bottom, 0px)); background: #fff; border-top: 1px solid #DDD8CA; }
  nav a, nav button { flex: 1; display: inline-flex; align-items: center; justify-content: center; height: 46px; border-radius: 999px; font: 600 15px system-ui, sans-serif; text-decoration: none; border: 1px solid #DDD8CA; background: #fff; color: #0B0E0A; cursor: pointer; }
  nav .go { background: #0B0E0A; color: #F2EFE6; border-color: #0B0E0A; }
</style></head>
<body>
<header><h1>${esc(venue)}</h1><p>Receipt ${esc(number)}</p></header>
<main><div id="paper" role="img" aria-label="Receipt ${esc(number)}"><p>Loading your receipt…</p></div></main>
<nav><a href="${pdf}?save=1" download>Download PDF</a><button type="button" class="go" id="share">Share</button></nav>
<script type="module">
  const paper = document.getElementById('paper');
  const pdfUrl = ${JSON.stringify(pdf)};
  try {
    const lib = await import('/vendor/pdfjs/pdf.min.mjs?v=4.4.168');
    lib.GlobalWorkerOptions.workerSrc = '/vendor/pdfjs/pdf.worker.min.mjs?v=4.4.168';
    const doc = await lib.getDocument({ url: pdfUrl, standardFontDataUrl: '/vendor/pdfjs/standard_fonts/', useSystemFonts: false, isEvalSupported: false }).promise;
    const page = await doc.getPage(1);
    const one = page.getViewport({ scale: 1 });
    const css = Math.min(paper.clientWidth || 360, 380);
    const dpr = Math.min(window.devicePixelRatio || 1, 3);
    const view = page.getViewport({ scale: (css / one.width) * dpr });
    const c = document.createElement('canvas');
    c.width = Math.ceil(view.width); c.height = Math.ceil(view.height);
    await page.render({ canvasContext: c.getContext('2d'), viewport: view }).promise;
    paper.replaceChildren(c);
  } catch {
    paper.innerHTML = '<p><a href="' + pdfUrl + '">Open the receipt (PDF)</a></p>';
  }
  document.getElementById('share').onclick = async () => {
    try {
      if (navigator.share) await navigator.share({ title: document.title, url: location.href });
      else { await navigator.clipboard.writeText(location.href); document.getElementById('share').textContent = 'Link copied'; }
    } catch { /* cancelled */ }
  };
</script>
</body></html>`);
    } catch (e) { next(e); }
  });

  return router;
}

module.exports = { publicReceiptRoutes, receiptToken, readToken, receiptUrl, officeKey, officeSig };
