/**
 * "Send their card to their phone" (Vesopa Go's Customers, 2026-12-24): the
 * link to a member's card for Apple Wallet or Google Wallet, by email.
 *
 *   POST /till/customers/:id/card   (terminal token)  -> { sent: true }
 *
 * It goes to the address the venue has for that customer and to no other: the
 * till sends an id, never an address, so nobody's card can be sent to somebody
 * else from here. The link is the one a clerk already shows as a code
 * (GET /till/wallet/passes), signed and made fresh.
 */
const { layout, onColour, esc } = require('./loyalty_email');

const KINDS = ['loyalty', 'customer']; // customer is the membership card (wallet_google.js)
const EMAIL = /^[^\s@<>"]+@[^\s@<>"]+\.[a-z]{2,}$/i;
const AGAIN_MS = 60_000; // one customer
const HOUR = 3600_000;
const PER_HOUR = 60; // one device

const refuse = (status, message) => Object.assign(new Error(message), { status });

function cardEmail({ venue, colour, name, cards }) {
  const brand = { name: venue, colours: { primary: colour } };
  const primary = /^#[0-9a-f]{6}$/i.test(String(colour)) ? colour : '#111111';
  const first = String(name || '').trim().split(/\s+/)[0] || '';
  const button = (c) => `
      <p style="margin:0 0 14px 0;"><a href="${esc(c.url)}" style="display:inline-block;background:${primary};color:${onColour(primary)};text-decoration:none;font-family:Arial, 'Helvetica Neue', Helvetica, sans-serif;font-weight:700;font-size:17px;line-height:1.2;padding:15px 24px;border-radius:12px;">Add your ${esc(c.label.toLowerCase())}</a></p>`;
  return {
    subject: `Your card from ${venue}`,
    html: layout(brand, {
      preheader: `Add your ${venue} card to your phone.`,
      body: `
      <p style="margin:0 0 14px 0;">Hello${first ? ` ${esc(first)}` : ''},</p>
      <p style="margin:0 0 18px 0;">Here is your card from ${esc(venue)}. Open this email on your phone and add it to Apple Wallet or Google Wallet. Show it when you visit.</p>${cards.map(button).join('')}`,
      footerNote: `You are getting this because ${venue} sent you your card.`,
    }),
    text: `Hello${first ? ` ${first}` : ''},\n\nHere is your card from ${venue}. Open this on your phone and add it to Apple Wallet or Google Wallet:\n\n${cards.map((c) => `${c.label}: ${c.url}`).join('\n')}\n\nShow it when you visit.`,
  };
}

function sendCardRoute({ pool, readBrand, loadSubject, shortLink, labels, sendMail = (m) => require('./mailer').sendMail(m), now = Date.now }) {
  const last = new Map(); // office|customer -> when
  const byDevice = new Map(); // device -> [when]
  return async (req, res, next) => {
    try {
      const office = req.office;
      const id = String(req.params.id || '');
      const [[customer]] = await pool.query('SELECT id, name, email FROM epos_customers WHERE id = ? AND email_key = ? LIMIT 1', [id, office]);
      if (!customer) throw refuse(404, 'That customer is not here any more.');
      const to = String(customer.email || '').trim();
      if (!EMAIL.test(to)) throw refuse(400, 'They have no email address yet. Add it with Edit.');

      const t = now();
      for (const [k, at] of last) if (t - at >= AGAIN_MS) last.delete(k);
      const key = `${office}|${customer.id}`;
      if (last.has(key)) throw refuse(429, 'Their card was sent a moment ago. Ask them to look in their email.');
      const device = `${office}|${(req.terminal && (req.terminal.terminal || req.terminal.name)) || ''}`;
      const recent = (byDevice.get(device) || []).filter((at) => t - at < HOUR);
      if (recent.length >= PER_HOUR) throw refuse(429, 'Too many cards sent from here in an hour.');

      const brand = await readBrand(office);
      const cards = [];
      if (Number(brand.enabled) === 1) {
        for (const kind of KINDS) {
          if (!Number(brand[`${kind}_enabled`] ?? 0)) continue;
          if (!(await loadSubject(office, kind, customer.id).catch(() => null))) continue;
          cards.push({ label: labels[kind], url: shortLink(office, kind, customer.id).replace('/wallet/s/', '/wallet/c/') });
        }
      }
      if (!cards.length) throw refuse(409, 'Cards for phones are not switched on. Turn them on in the back office, under Wallet.');

      last.set(key, t); // before the wait, so two quick taps are one email
      byDevice.set(device, [...recent, t]);
      const [[row]] = await pool.query('SELECT name FROM offices WHERE contact_email = ?', [office]);
      const venue = (row && row.name) || brand.issuer_name || brand.program_name || 'your venue';
      const ok = await Promise.resolve(sendMail({ to, fromName: venue, ...cardEmail({ venue, colour: brand.hex_background, name: customer.name, cards }) }))
        .catch((e) => { console.error('[customer card]', e.message); return false; });
      if (!ok) {
        last.delete(key);
        throw refuse(503, 'The email could not be sent just now. Try again in a moment.');
      }
      res.json({ sent: true });
    } catch (e) {
      if (e.status) return res.status(e.status).json({ error: e.message });
      next(e);
    }
  };
}

module.exports = { sendCardRoute, cardEmail };
