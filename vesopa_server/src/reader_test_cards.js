'use strict';

/**
 * The cards a test venue holds, for the Vesopa Reader Sim (an Android phone
 * pretending to be a Vesopa Reader: nfc_magstripe_qr_bluetooth_mock_input_for_vesopaGo/).
 *
 * Owner, 2026-12-15: "use the vesopa kitchen venue data as its our test venue".
 * The sim lists the venue's member, gift, gym and staff cards so a tester can
 * "tap" one without the plastic. Only a TEST venue answers: the list is real
 * card numbers, and on a trading venue a card number is money (a gift card)
 * or a key (a staff card). The office comes off the reader's own signed token,
 * never a query string.
 *
 *   GET /api/reader/test-cards   (reader token)  -> { venue, prefixes, cards: [...] }
 *
 * READER_TEST_OFFICES (comma separated) names the test venues; The Vesopa
 * Kitchen's office is the default.
 */

const DEFAULT_TEST_OFFICES = 'manager@vesopa.co.uk';
const MAX_EACH = 40;

function testOffices(env = process.env) {
  return new Set(
    String(env.READER_TEST_OFFICES || DEFAULT_TEST_OFFICES)
      .split(',')
      .map((s) => s.trim().toLowerCase())
      .filter(Boolean),
  );
}

const isTestOffice = (office, env = process.env) => testOffices(env).has(String(office || '').trim().toLowerCase());

/** The first name only: a tester needs to tell cards apart, not read the members' list. */
const firstName = (name) => String(name || '').trim().split(/\s+/)[0].slice(0, 30);

const startsWith = (number, prefix) => !!prefix && String(number).startsWith(prefix);

/** Which programme a member's card number is in, by the venue's prefixes. */
function kindOf(number, p) {
  if (startsWith(number, p.gym)) return 'gym';
  if (startsWith(number, p.membership)) return 'membership';
  return 'loyalty';
}

/** The venue's cards, read from the database. Nothing is written. */
function testCardsFrom(pool) {
  return async (office) => {
    const [[s]] = await pool.query('SELECT * FROM epos_card_settings WHERE office = ? LIMIT 1', [office]);
    const prefixes = {
      clerk: (s && s.clerk_prefix) || '9999',
      loyalty: (s && s.loyalty_prefix) || '9998',
      gift: (s && s.gift_prefix) || '9878',
      membership: (s && s.membership_prefix) || '',
      gym: (s && s.gym_prefix) || '',
    };
    const [members] = await pool.query(
      `SELECT name, card_number, points_balance, membership_expiry FROM epos_customers
        WHERE email_key = ? AND card_number IS NOT NULL AND card_number <> ''
        ORDER BY updated_at DESC LIMIT ?`,
      [office, MAX_EACH * 2],
    );
    const [gifts] = await pool.query(
      `SELECT code, balance_minor, currency, status, expires_on FROM epos_gift_cards
        WHERE office = ? ORDER BY (status = 'active') DESC, created_at DESC LIMIT ?`,
      [office, MAX_EACH],
    );
    const [staff] = await pool.query(
      `SELECT id, clark_name, swipe_card FROM bo_clarks
        WHERE email = ? AND swipe_card IS NOT NULL AND swipe_card <> '' ORDER BY id LIMIT ?`,
      [office, MAX_EACH],
    );
    const day = (d) => (d ? new Date(d).toISOString().slice(0, 10) : null);
    const cards = [
      ...members.map((m) => ({
        kind: kindOf(m.card_number, prefixes),
        number: String(m.card_number),
        name: firstName(m.name),
        points: Number(m.points_balance) || 0,
        expires: day(m.membership_expiry),
      })),
      ...gifts.map((g) => ({
        kind: 'gift',
        number: String(g.code),
        balance_minor: Number(g.balance_minor) || 0,
        currency: g.currency || 'GBP',
        status: g.status,
        expires: day(g.expires_on),
      })),
      ...staff.map((c) => ({ kind: 'staff', number: String(c.swipe_card), name: firstName(c.clark_name) })),
    ];
    return { prefixes, cards };
  };
}

module.exports = { isTestOffice, testOffices, testCardsFrom, DEFAULT_TEST_OFFICES };
