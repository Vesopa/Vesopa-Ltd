/**
 * One receipt as a PDF: the Vesopa EPOS till's own receipt, drawn on the server.
 *
 * Owner, 2026-12-10: "I want the exact pdf receipt to be shown here rendering
 * inline in the browsers. Exact receipt from the Vesopa EPOS." The back office
 * used to draw its own slip with the venue's name and nothing else. This is a
 * port, section for section, of the till's `buildReceiptPdf()`
 * (vesopa_epos/lib/ui/receipt_pdf.dart): the same roll width (80mm or 58mm),
 * type sizes, rules, TOTAL bar, VAT analysis, footer, barcode and QR, and
 * everything venue-specific from the venue's receipt design (`epos_branding`,
 * the back office's Receipt Designer), which is what the till reads too.
 * Keep the two in step: a change to one is a change to the other.
 *
 * A copy printed from the back office is marked *** REPRINT *** as the till
 * marks its reprints, and a refunded bill carries the refunds, so neither can
 * pass for a second sale or an unrefunded one.
 *
 * Also used by QR pay's receipt and the Tap e-mail (with their venue's design).
 */
const fs = require('fs');
const path = require('path');
const PDFDocument = require('pdfkit');
const qr = require('./qr');

const MM = 72 / 25.4;

/** The receipt design's defaults: the same as the back office's and the till's (`Branding.fromJson`). */
const BRANDING_DEFAULTS = {
  venue_name: '', logo_url: null, address_line1: '', address_line2: '',
  city: '', postcode: '', phone: '', website: '', vat_number: '',
  company_number: '', header_note: '',
  footer_message: 'Thank you for your custom', footer_note: '',
  social_line: '', paper_width_mm: 80, show_logo: 1, show_vat_breakdown: 1,
  show_barcode: 1, show_qr: 0, qr_url: '', show_served_by: 1, show_powered_by: 1,
};

const flag = (v) => v === true || v === 1 || v === '1' || v === 'true';
const int = (v) => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.round(n) : 0;
};
const str = (v) => (v == null ? '' : String(v)).trim();

/** £1,234.50, as the till's NumberFormat.currency(en_GB, £) writes it. */
function money(minor) {
  const n = Number(minor) || 0;
  const sign = n < 0 ? '-' : '';
  return `${sign}£${(Math.abs(n) / 100).toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

/** Quantities print as "2" not "2.00", but "1.5" stays "1.5" for weighed goods (till: `_qty`). */
const qtyText = (q) => (q % 1 === 0 ? q.toFixed(0) : q.toFixed(2));

/** The first 8 characters, upper case, no dashes: what staff read out and the barcode holds. */
const receiptNumber = (id) => {
  const clean = String(id || '').replace(/-/g, '').toUpperCase();
  return clean.length <= 8 ? clean : clean.slice(0, 8);
};

const TENDERS = { cash: 'Cash', card: 'Card', voucher: 'Voucher', account: 'On account' };
/** The till's `_tenderLabel`, plus "(Dojo)" for a Dojo card payment as the back office names it. */
function tenderLabel(p) {
  const m = str(p.method).toLowerCase();
  let base = TENDERS[m] || (m ? m[0].toUpperCase() + m.slice(1) : 'Payment');
  if (m === 'giftcard') base = 'Gift card';
  return p.reference && String(p.reference).startsWith('pi_') ? `${base} (Dojo)` : base;
}

/** "2 x £20, 1 x £5" from "2000x2,500x1" (till: CashTally.describe). */
function cashTally(raw) {
  const counts = [];
  for (const part of str(raw).split(',')) {
    const [v, c] = part.split('x').map((x) => parseInt(String(x).trim(), 10));
    if (v > 0 && c > 0) counts.push([v, c]);
  }
  counts.sort((a, b) => b[0] - a[0]);
  return counts.map(([v, c]) => `${c} x ${v % 100 === 0 ? `£${v / 100}` : `£${(v / 100).toFixed(2)}`}`).join(', ');
}

/** "Muzahid Islam" -> "M. Islam": short, as the owner asked. */
const shortName = (name) => {
  const parts = str(name).split(/\s+/).filter(Boolean);
  if (parts.length < 2) return parts[0] || '';
  return `${parts[0][0].toUpperCase()}. ${parts[parts.length - 1]}`;
};

const TRAINING = 'TRAINING - NOT A VALID RECEIPT';
const STATUS = { part_refunded: '*** PART REFUNDED ***', refunded: '*** REFUNDED ***' };

// Dates as the till prints them: "Thu 10 Dec 2026" and "14:18", UK time.
const dateStamp = (d) => new Date(d).toLocaleDateString('en-GB', { timeZone: 'Europe/London', weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' }).replace(/,/g, '');
const timeStamp = (d) => new Date(d).toLocaleTimeString('en-GB', { timeZone: 'Europe/London', hour: '2-digit', minute: '2-digit' });

// The standard PDF fonts speak Windows-1252: anything outside it would print
// as nothing, so it is degraded to a question mark, as the till degrades text
// its font cannot draw (ReceiptFonts.safeText).
const safe = (s) => String(s ?? '').replace(/[^\x20-\x7E -ÿ€–—‘’“”•…£]/g, '?');

// ---- Code 128 (set B), for the receipt number --------------------------------

const C128 = ('212222 222122 222221 121223 121322 131222 122213 122312 132212 221213 221312 231212 112232 122132 122231 113222 ' +
  '123122 123221 223211 221132 221231 213212 223112 312131 311222 321122 321221 312212 322112 322211 212123 212321 232121 ' +
  '111323 131123 131321 112313 132113 132311 211313 231113 231311 112133 112331 132131 113123 113321 133121 313121 211331 ' +
  '231131 213113 213311 213131 311123 311321 331121 312113 312311 332111 314111 221411 431111 111224 111422 121124 121421 ' +
  '141122 141221 112214 112412 122114 122411 142112 142211 241211 221114 413111 241112 134111 111242 121142 121241 114212 ' +
  '124112 124211 411212 421112 421211 212141 214121 412121 111143 111341 131141 114113 114311 411113 411311 113141 114131 ' +
  '311141 411131 211412 211214 211232 2331112').split(' ');

/** Bar and space widths (in modules) for `text` in Code 128 set B, start to stop. */
function code128(text) {
  const values = [...String(text)].map((ch) => ch.charCodeAt(0) - 32).filter((v) => v >= 0 && v < 95);
  let sum = 104;
  values.forEach((v, i) => { sum += v * (i + 1); });
  const codes = [104, ...values, sum % 103, 106];
  return codes.flatMap((c) => [...C128[c]].map(Number));
}

// ---- The venue's design -------------------------------------------------------

/** The venue's receipt design (`epos_branding`) with the defaults filled in; never throws. */
async function loadBranding(pool, office) {
  try {
    const [[row]] = await pool.query('SELECT * FROM epos_branding WHERE office = ?', [office]);
    return { ...BRANDING_DEFAULTS, ...(row || {}) };
  } catch {
    return { ...BRANDING_DEFAULTS };
  }
}

const UPLOADS = path.join(__dirname, '..', 'public', 'uploads');
/** The logo's bytes when it is a PNG or JPEG kept by this server; anything else is left off. */
function logoBytes(url) {
  const u = str(url);
  const m = /^(?:https?:\/\/[^/]+)?\/uploads\/([A-Za-z0-9._-]+)$/.exec(u);
  if (!m) return null;
  try {
    const buf = fs.readFileSync(path.join(UPLOADS, m[1]));
    const png = buf.length > 8 && buf[0] === 0x89 && buf[1] === 0x50;
    const jpg = buf.length > 3 && buf[0] === 0xff && buf[1] === 0xd8;
    return png || jpg ? buf : null;
  } catch {
    return null;
  }
}

// ---- The receipt --------------------------------------------------------------

/**
 * @param {{order, lines, payments, status}} r   as GET /api/receipts/:id sends it
 * @param {string} venue                         the venue's name, when the design has none
 * @param {{branding?: object, reprint?: boolean, logo?: Buffer|null, receiptUrl?: string}} [opts]
 *   receiptUrl: the customer's own copy online (src/public_receipt.js), as a QR at the foot
 * @returns {Promise<Buffer>}
 */
function receiptPdf(r, venue, opts = {}) {
  const { order = {}, lines = [], payments = [], status } = r;
  const b = { ...BRANDING_DEFAULTS, ...(opts.branding || {}) };
  const reprint = opts.reprint !== false;
  const narrow = int(b.paper_width_mm) === 58;
  const WIDTH = (narrow ? 58 : 80) * MM;
  const MARGIN = (narrow ? 3.5 : 5) * MM;
  const inner = WIDTH - MARGIN * 2;
  const base = narrow ? 7.5 : 8.5;
  const logo = opts.logo !== undefined ? opts.logo : (flag(b.show_logo) ? logoBytes(b.logo_url) : null);

  // What the till's ReceiptSummary carries, from the order row.
  const total = int(order.total_minor);
  const discount = int(order.discount_minor);
  const voucher = int(order.voucher_minor);
  const service = int(order.service_minor);
  const hasVoucher = voucher > 0 || !!str(order.voucher_code);
  const gross = total + discount + voucher - service;
  const training = flag(order.training);
  const closed = order.closed_at || new Date();
  const paid = payments.reduce((s, p) => s + int(p.amount_minor), 0);
  const change = paid - total;
  const pointsBalance = order.points_balance == null || order.points_balance === '' ? null : int(order.points_balance);

  // VAT by rate, as the till works it out from the lines.
  const vatByRate = new Map();
  if (flag(b.show_vat_breakdown)) {
    for (const l of lines) {
      const rate = Number(l.tax_percentage) || 0;
      if (rate <= 0) continue;
      const lineGross = Math.round((Number(l.unit_price_minor) || 0) * (Number(l.quantity) || 1));
      const net = Math.round(lineGross / (1 + rate / 100));
      const prev = vatByRate.get(rate) || { net: 0, vat: 0 };
      vatByRate.set(rate, { net: prev.net + net, vat: prev.vat + (lineGross - net) });
    }
  }

  const draw = (doc, measuring) => {
    let y = MARGIN;
    const font = (bold, italic) => doc.font(bold ? 'Helvetica-Bold' : italic ? 'Helvetica-Oblique' : 'Helvetica');

    const centred = (s, { size = base, bold = false, color = '#000', gap = 0, spacing = 0 } = {}) => {
      font(bold).fontSize(size);
      const o = { width: inner, align: 'center', characterSpacing: spacing };
      const t = safe(s);
      const h = doc.heightOfString(t, o);
      if (!measuring) doc.fillColor(color).text(t, MARGIN, y, o);
      y += h + gap;
    };
    const small = (s, gap = 0) => centred(s, { size: base - 1, color: '#616161', gap });

    // Label left (wraps), amount right: a long item name never pushes the price off the roll.
    const row = (left, right, { bold = false, size = base, color = '#000', indent = 0 } = {}) => {
      font(bold).fontSize(size);
      const r = safe(right);
      const rw = r ? doc.widthOfString(r) : 0;
      const lw = Math.max(20, inner - indent - rw - (r ? 6 : 0));
      const l = safe(left);
      const h = Math.max(doc.heightOfString(l || ' ', { width: lw, lineGap: 1.2 }), doc.currentLineHeight());
      y += 0.8;
      if (!measuring) {
        doc.fillColor(color).text(l, MARGIN + indent, y, { width: lw, lineGap: 1.2 });
        if (r) doc.text(r, MARGIN + inner - rw, y, { width: rw + 1, lineBreak: false });
      }
      y += h + 0.8;
    };
    // An item: its quantity in bold, its name beside it wrapping under the name
    // (not under the quantity), its price on the right of the first line.
    const itemRow = (qty, name, right) => {
      const size = base + 0.5;
      font(true).fontSize(size);
      const q = `${qty}`;
      const qw = Math.max(doc.widthOfString(q) + 5, 12);
      const r = safe(right);
      font(false).fontSize(size);
      const rw = r ? doc.widthOfString(r) : 0;
      const nw = Math.max(20, inner - qw - rw - (r ? 6 : 0));
      const n = safe(name);
      const h = Math.max(doc.heightOfString(n, { width: nw, lineGap: 1.2 }), doc.currentLineHeight());
      y += 1.2;
      if (!measuring) {
        font(true).fontSize(size).fillColor('#000').text(q, MARGIN, y, { lineBreak: false });
        font(false).fontSize(size).text(n, MARGIN + qw, y, { width: nw, lineGap: 1.2 });
        if (r) doc.text(r, MARGIN + inner - rw, y, { width: rw + 1, lineBreak: false });
      }
      y += h + 1.2;
      return qw;
    };
    const indented = (s, { italic = false, size = base - 1, color = '#616161', left = 10 } = {}) => {
      font(false, italic).fontSize(size);
      const t = safe(s);
      const h = doc.heightOfString(t, { width: inner - left });
      if (!measuring) doc.fillColor(color).text(t, MARGIN + left, y, { width: inner - left });
      y += h + 1;
    };
    // Section rules: a dashed hairline between sections, a solid heavy one before the footer.
    const rule = (heavy = false) => {
      y += 4;
      if (!measuring) {
        if (heavy) doc.rect(MARGIN, y, inner, 1.1).fill('#000');
        else doc.save().moveTo(MARGIN, y + 0.25).lineTo(MARGIN + inner, y + 0.25).lineWidth(0.5).dash(2, { space: 1.6 }).strokeColor('#8a8a8a').stroke().undash().restore();
      }
      y += (heavy ? 1.1 : 0.5) + 4;
    };
    const boxed = (s) => {
      font(true).fontSize(base);
      const t = safe(s);
      // pdfkit's line height carries the descender below the text: the box is
      // padded so the words sit in its middle, as on the till's roll.
      const th = doc.heightOfString(t, { width: inner, align: 'center' });
      const h = th + 3;
      if (!measuring) {
        doc.lineWidth(0.8).strokeColor('#000').rect(MARGIN, y, inner, h).stroke();
        doc.fillColor('#000').text(t, MARGIN, y + 2.6, { width: inner, align: 'center' });
      }
      y += h;
    };

    // ---- Header ----
    if (logo) {
      try {
        const img = doc.openImage(logo);
        const maxH = narrow ? 38 : 48;
        const maxW = narrow ? 110 : 150;
        const k = Math.min(maxW / img.width, maxH / img.height, 1);
        const w = img.width * k;
        const h = img.height * k;
        if (!measuring) doc.image(img, MARGIN + (inner - w) / 2, y, { width: w, height: h });
        y += h + 5;
      } catch {
        // An image pdfkit cannot read is left off, as the till leaves off one it cannot fetch.
      }
    }
    centred((str(b.venue_name) || venue || 'Vesopa EPOS').toUpperCase(), { size: narrow ? 12 : 14, bold: true, spacing: 0.7, gap: 2 });
    for (const line of [b.address_line1, b.address_line2, [str(b.city), str(b.postcode)].filter(Boolean).join(' ')].map(str).filter(Boolean)) {
      y += 1.5;
      small(line);
    }
    if (str(b.phone)) small(`Tel ${str(b.phone)}`);
    if (str(b.website)) small(str(b.website));
    if (str(b.vat_number)) { y += 1; small(`VAT No ${str(b.vat_number)}`); }
    if (str(b.header_note)) { y += 3; small(str(b.header_note)); }
    if (training) { y += 4; boxed(TRAINING); }
    if (reprint) { y += 4; boxed('*** REPRINT ***'); }
    rule();

    // ---- Sale context ----
    row('Date', dateStamp(closed), { size: base - 0.5 });
    row('Time', timeStamp(closed), { size: base - 0.5 });
    if (order.table_number != null && order.table_number !== '') row('Table', String(order.table_number), { size: base - 0.5 });
    if (int(order.covers) > 0) row('Covers', String(int(order.covers)), { size: base - 0.5 });
    if (flag(b.show_served_by) && str(order.clerk_name)) row('Served by', str(order.clerk_name), { size: base - 0.5 });
    if (str(order.customer_name)) row('Customer', str(order.customer_name), { size: base - 0.5 });
    rule();

    // ---- Items ----
    let lastIndent = 12;
    for (const l of lines) {
      const q = Number(l.quantity) || 1;
      const lineTotal = Math.round((Number(l.unit_price_minor) || 0) * q);
      const mod = flag(l.is_modifier);
      if (mod) {
        // A modifier belongs to the item above: smaller, grey, under its name.
        row(`+ ${l.name}`, lineTotal === 0 ? '' : money(lineTotal), { size: base - 1, color: '#555555', indent: 12 });
      } else {
        lastIndent = itemRow(qtyText(q), l.name, money(lineTotal));
        if (q !== 1) indented(`@ ${money(l.unit_price_minor)} each`, { left: lastIndent });
      }
      if (str(l.note)) indented(`* ${str(l.note)}`, { italic: true, color: '#000', left: mod ? 18 : lastIndent });
    }
    rule();

    // ---- Money ----
    if (discount > 0 || hasVoucher || service > 0) row('Subtotal', money(gross));
    if (discount > 0) row('Discount', `-${money(discount)}`);
    if (hasVoucher) row(str(order.voucher_code) ? `Voucher ${str(order.voucher_code)}` : 'Voucher', `-${money(voucher)}`);
    if (service > 0) row('Service', money(service));
    y += 2;
    {
      const size = narrow ? 11.5 : 13;
      font(true).fontSize(size);
      const h = doc.currentLineHeight() + 6;
      if (!measuring) {
        doc.rect(MARGIN, y, inner, h).fill('#eeeeee');
        const amount = safe(money(total));
        const aw = doc.widthOfString(amount);
        doc.fillColor('#000').text('TOTAL', MARGIN + 4, y + 3, { lineBreak: false });
        doc.text(amount, MARGIN + inner - 4 - aw, y + 3, { lineBreak: false });
      }
      y += h + 3;
    }

    // ---- Tenders ----
    for (const p of payments) {
      row(tenderLabel(p), money(p.amount_minor));
      const counted = cashTally(p.cash_breakdown);
      if (counted) indented(counted, { left: 8 });
    }
    if (change > 0 && payments.length) row('Change', money(change), { bold: true });

    // ---- Refunds (back office copies) ----
    if (status && STATUS[status.status]) {
      y += 3;
      boxed(STATUS[status.status]);
      y += 1;
      for (const f of status.refunds || []) {
        // Short: the time, or the day and time when it was another day.
        const sameDay = dateStamp(f.at) === dateStamp(closed);
        row(`Refund ${sameDay ? '' : `${dateStamp(f.at).replace(/ \d{4}$/, '')} `}${timeStamp(f.at)}`, `-${money(f.amount_minor)}`, { color: '#b3261e' });
        const who = [shortName(f.staff_name), str(f.reason)].filter(Boolean).join(' · ');
        if (who) indented(who, { left: 8 });
      }
      if (!(status.refunds || []).length && int(status.refunded_minor) > 0) {
        row('Refunded', `-${money(status.refunded_minor)}`, { color: '#b3261e' });
      }
    }

    // ---- VAT ----
    if (vatByRate.size) {
      rule();
      font(false).fontSize(base - 1);
      const lh = doc.currentLineHeight() + 1.2;
      const col = (s, x, w, align) => { if (!measuring) doc.fillColor('#616161').text(safe(s), x, y, { width: w, align, lineBreak: false }); };
      const w3 = inner * 3 / 11;
      const w4 = inner * 4 / 11;
      col('VAT ANALYSIS', MARGIN, inner, 'left');
      y += lh + 1;
      col('Rate', MARGIN, w3, 'left'); col('Net', MARGIN + w3, w4, 'right'); col('VAT', MARGIN + w3 + w4, w4, 'right');
      y += lh;
      for (const rate of [...vatByRate.keys()].sort((a, c) => a - c)) {
        const v = vatByRate.get(rate);
        col(`${qtyText(rate)}%`, MARGIN, w3, 'left'); col(money(v.net), MARGIN + w3, w4, 'right'); col(money(v.vat), MARGIN + w3 + w4, w4, 'right');
        y += lh;
      }
    } else if (int(order.tax_minor) > 0) {
      row('VAT included', money(order.tax_minor), { size: base - 1 });
    }

    // ---- Loyalty ----
    if (int(order.points_earned) > 0 || int(order.points_redeemed) > 0 || pointsBalance != null) {
      rule();
      if (int(order.points_redeemed) > 0) row('Points redeemed', `-${int(order.points_redeemed)}`, { size: base - 0.5 });
      if (int(order.points_earned) > 0) row('Points earned', String(int(order.points_earned)), { size: base - 0.5 });
      if (pointsBalance != null) row('Points balance', String(pointsBalance), { bold: true, size: base - 0.5 });
    }

    rule(true);
    if (training) { centred(TRAINING, { bold: true }); rule(true); }

    // ---- Footer ----
    y += 2;
    if (str(b.footer_message)) centred(str(b.footer_message), { size: narrow ? 9 : 10, bold: true });
    if (str(b.footer_note)) { y += 2; small(str(b.footer_note)); }
    if (str(b.social_line)) { y += 2; small(str(b.social_line)); }

    const number = receiptNumber(order.id);
    if (flag(b.show_barcode) && number) {
      y += 6;
      const widths = code128(number);
      const modules = widths.reduce((s, w) => s + w, 0);
      const target = narrow ? 120 : 160;
      const m = target / modules;
      let x = MARGIN + (inner - target) / 2;
      if (!measuring) {
        widths.forEach((w, i) => {
          if (i % 2 === 0) doc.rect(x, y, w * m, 30).fill('#000');
          x += w * m;
        });
      }
      y += 30;
    }
    if (flag(b.show_qr) && str(b.qr_url)) {
      y += 5;
      try {
        const { matrix } = qr.encode(str(b.qr_url));
        const n = matrix.length;
        const cell = 52 / n;
        const x0 = MARGIN + (inner - 52) / 2;
        if (!measuring) {
          for (let r0 = 0; r0 < n; r0++) {
            for (let c = 0; c < n; c++) if (matrix[r0][c]) doc.rect(x0 + c * cell, y + r0 * cell, cell + 0.02, cell + 0.02).fill('#000');
          }
        }
        y += 52 + 2;
        // Which of the two codes is which: the venue's says where it goes.
        let host = '';
        try { host = new URL(str(b.qr_url)).host.replace(/^www\./, ''); } catch { host = ''; }
        if (host) small(host);
      } catch {
        // A link too long for a code is left off.
      }
    }
    if (str(opts.receiptUrl)) {
      y += 7;
      try {
        const { matrix } = qr.encode(str(opts.receiptUrl));
        const n = matrix.length;
        const side = narrow ? 58 : 66;
        const cell = side / n;
        const x0 = MARGIN + (inner - side) / 2;
        if (!measuring) {
          for (let r0 = 0; r0 < n; r0++) {
            for (let c = 0; c < n; c++) if (matrix[r0][c]) doc.rect(x0 + c * cell, y + r0 * cell, cell + 0.02, cell + 0.02).fill('#000');
          }
        }
        y += side + 3;
        centred('Scan for your receipt', { size: base - 1, bold: true });
      } catch {
        // An address too long for a code is left off.
      }
    }
    y += 4;
    small(`Receipt ${number}`);
    if (str(b.company_number)) small(`Co. No ${str(b.company_number)}`);
    if (flag(b.show_powered_by)) {
      y += 4;
      font(false).fontSize(base - 1.5);
      const t = 'Powered by VESOPA EPOS';
      const h = doc.heightOfString(t, { width: inner, align: 'center' });
      if (!measuring) doc.fillColor('#757575').text(t, MARGIN, y, { width: inner, align: 'center' });
      y += h;
    }
    // Feed clear of the tear bar.
    y += 10;
    return y + MARGIN;
  };

  // Two passes: measure the height on a throwaway document, then draw on a page
  // exactly that tall, as the till's roll is as long as the receipt.
  const probe = new PDFDocument({ size: [WIDTH, 4000], margin: 0, autoFirstPage: true });
  const height = Math.ceil(draw(probe, true));
  probe.end();

  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({
      size: [WIDTH, Math.max(height, 120)],
      margin: 0,
      info: { Title: `Receipt ${receiptNumber(order.id)}`, Author: str(b.venue_name) || venue || 'Vesopa EPOS', Creator: 'Vesopa EPOS' },
    });
    const chunks = [];
    doc.on('data', (c) => chunks.push(c));
    doc.on('end', () => resolve(Buffer.concat(chunks)));
    doc.on('error', reject);
    draw(doc, false);
    doc.end();
  });
}

module.exports = { receiptPdf, loadBranding, money, code128, receiptNumber, BRANDING_DEFAULTS };
