/**
 * A venue's country: what money it counts in, its clock and how it is paid
 * (owner, 2026-12-09: Bangladesh merchants on Vesopa Go's test builds, paid
 * by a QR per bill through BosheBoshe).
 *
 * Kept in its own table, bo_venue_region, keyed by the venue's email like
 * the other per-venue tables. A venue with no row is a UK venue, exactly as
 * every venue was before, so nothing changes for them.
 */
'use strict';

const COUNTRIES = {
  GB: {
    country: 'GB', name: 'United Kingdom', currency: 'GBP', symbol: '£', timezone: 'Europe/London', locale: 'en-GB',
    dial: '+44', vat_rates: [['Standard', 20, 1], ['Reduced', 5, 0], ['Zero', 0, 0]],
    qr_provider: 'dojo', min_minor: 30, max_minor: 1_000_000,
  },
  BD: {
    country: 'BD', name: 'Bangladesh', currency: 'BDT', symbol: '৳', timezone: 'Asia/Dhaka', locale: 'en-BD',
    dial: '+880', vat_rates: [['No VAT', 0, 1]],
    // ৳10 to ৳5,00,000 a QR payment: SSLCommerz takes ৳10 and up.
    qr_provider: 'bosheboshe', min_minor: 1000, max_minor: 50_000_000,
  },
};

/** Bangladesh's 64 districts, for the address in place of a postcode. */
const BD_DISTRICTS = [
  'Bagerhat', 'Bandarban', 'Barguna', 'Barishal', 'Bhola', 'Bogura', 'Brahmanbaria', 'Chandpur', 'Chapai Nawabganj',
  'Chattogram', 'Chuadanga', "Cox's Bazar", 'Cumilla', 'Dhaka', 'Dinajpur', 'Faridpur', 'Feni', 'Gaibandha', 'Gazipur',
  'Gopalganj', 'Habiganj', 'Jamalpur', 'Jashore', 'Jhalokati', 'Jhenaidah', 'Joypurhat', 'Khagrachhari', 'Khulna',
  'Kishoreganj', 'Kurigram', 'Kushtia', 'Lakshmipur', 'Lalmonirhat', 'Madaripur', 'Magura', 'Manikganj', 'Meherpur',
  'Moulvibazar', 'Munshiganj', 'Mymensingh', 'Naogaon', 'Narail', 'Narayanganj', 'Narsingdi', 'Natore', 'Netrokona',
  'Nilphamari', 'Noakhali', 'Pabna', 'Panchagarh', 'Patuakhali', 'Pirojpur', 'Rajbari', 'Rajshahi', 'Rangamati',
  'Rangpur', 'Satkhira', 'Shariatpur', 'Sherpur', 'Sirajganj', 'Sunamganj', 'Sylhet', 'Tangail', 'Thakurgaon',
];

const DEFAULT = 'GB';
const countryOf = (c) => (COUNTRIES[String(c || '').toUpperCase()] ? String(c).toUpperCase() : null);
const rulesFor = (c) => COUNTRIES[countryOf(c) || DEFAULT];

/** Money as a person reads it: £1,234.50 or ৳1,23,450.00 (Bangladesh groups lakh and crore). */
function formatMoney(minor, currency = 'GBP') {
  const n = Number(minor || 0) / 100;
  const cur = String(currency || 'GBP').toUpperCase();
  if (cur === 'BDT') {
    const neg = n < 0;
    const [whole, frac] = Math.abs(n).toFixed(2).split('.');
    const last3 = whole.slice(-3);
    const rest = whole.slice(0, -3).replace(/\B(?=(\d{2})+(?!\d))/g, ',');
    return `${neg ? '-' : ''}৳${rest ? rest + ',' : ''}${last3}.${frac}`;
  }
  const symbol = cur === 'GBP' ? '£' : cur === 'EUR' ? '€' : cur === 'USD' ? '$' : `${cur} `;
  return `${n < 0 ? '-' : ''}${symbol}${Math.abs(n).toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

function regionStore(pool) {
  let ready = null;
  const cache = new Map();
  function ensure() {
    ready ||= pool.query(`CREATE TABLE IF NOT EXISTS bo_venue_region (
        office VARCHAR(190) CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci NOT NULL PRIMARY KEY,
        country CHAR(2) NOT NULL DEFAULT 'GB',
        currency CHAR(3) NOT NULL DEFAULT 'GBP',
        timezone VARCHAR(40) NOT NULL DEFAULT 'Europe/London',
        locale VARCHAR(10) NOT NULL DEFAULT 'en-GB',
        district VARCHAR(60) NULL,
        area VARCHAR(120) NULL,
        created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci`).catch((e) => { ready = null; throw e; });
    return ready;
  }

  /** The venue's region; a venue with no row (every venue before 2026-12-09) is GB. */
  async function regionFor(office) {
    const key = String(office || '').toLowerCase();
    const hit = cache.get(key);
    if (hit && Date.now() - hit.at < 60000) return hit.value;
    let row = null;
    try {
      await ensure();
      [[row]] = await pool.query('SELECT * FROM bo_venue_region WHERE office = ?', [key]);
    } catch (e) {
      console.warn('[region] read failed, taking GB:', e.message);
    }
    const r = rulesFor(row && row.country);
    const value = {
      country: r.country,
      currency: (row && row.currency) || r.currency,
      timezone: (row && row.timezone) || r.timezone,
      locale: (row && row.locale) || r.locale,
      symbol: r.symbol,
      district: (row && row.district) || null,
      area: (row && row.area) || null,
      qr_provider: r.qr_provider,
    };
    cache.set(key, { at: Date.now(), value });
    if (cache.size > 5000) cache.clear();
    return value;
  }

  /** Written once, when the venue is made (inside its transaction when given one). */
  async function setRegion(office, { country, district, area }, conn = pool) {
    const r = rulesFor(country);
    await ensure();
    await conn.execute(
      `INSERT INTO bo_venue_region (office, country, currency, timezone, locale, district, area) VALUES (?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE country = VALUES(country), currency = VALUES(currency), timezone = VALUES(timezone),
         locale = VALUES(locale), district = VALUES(district), area = VALUES(area)`,
      [String(office).toLowerCase(), r.country, r.currency, r.timezone, r.locale, district || null, area || null]);
    cache.delete(String(office).toLowerCase());
  }

  return { ensure, regionFor, setRegion };
}

/**
 * The address a sign-up gives: a UK postcode, or a Bangladesh district and
 * area. Throws a plain message the app and website show as it is.
 */
function checkAddress({ country, postcode, district, area }) {
  const c = countryOf(country) || DEFAULT;
  if (c === 'BD') {
    const d = BD_DISTRICTS.find((x) => x.toLowerCase() === String(district || '').trim().toLowerCase());
    if (!d) return { error: 'Choose the district the venue is in.' };
    const a = String(area || '').trim().replace(/\s+/g, ' ').slice(0, 120);
    if (a.length < 2) return { error: 'Give the area or thana the venue is in.' };
    return { country: c, district: d, area: a, postcode: null };
  }
  return { country: c, postcode: String(postcode || '').trim().toUpperCase().slice(0, 10), district: null, area: null };
}

module.exports = { COUNTRIES, BD_DISTRICTS, rulesFor, countryOf, formatMoney, regionStore, checkAddress };
