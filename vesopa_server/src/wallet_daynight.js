'use strict';

/**
 * A members' card with a day look and a night look.
 *
 * Pontardawe RFC (the owner, 2026-12-17): "choose A3 for night and A4 for
 * day". The card is black under the floodlights from sunset to sunrise at the
 * club, and white in daylight. A venue opts in with a `card` entry in
 * src/venue_looks.js naming where it is and what each phase looks like:
 *
 *   card: { lat, lon, day: { background, foreground, label, google }, night: { ... } }
 *
 * HOW A CARD CHANGES IN SOMEBODY'S WALLET
 *
 * Neither Wallet follows the time of day by itself, so the server does it:
 *
 *  - Every pass is built on demand (wallet.js applyLook asks phaseFor() which
 *    look is current), so a card added or refreshed at 9pm is already the
 *    night card.
 *  - At each sunset and sunrise, onChange() moves every card that is already
 *    out there. Apple: each of the venue's passes is "touched" and its phones
 *    get the usual empty push, so Wallet fetches the card again, silently
 *    (no changeMessage moves, so nothing is shown on the lock screen).
 *    Google: the venue's class is rebuilt with the other phase's colour and
 *    pictures, which Google applies to every card of that class at once.
 *
 * Sunrise and sunset are the NOAA approximation (zenith 90.833°: the sun's
 * upper edge on the horizon, with refraction), good to a minute or two, which
 * is all a card colour needs. The apps use the same rule (vesopa_loyalty), so
 * the card on the phone and the card in the app agree.
 */

const RAD = Math.PI / 180;

/** Day of the year, 1-366, in UTC. */
function dayOfYear(d) {
  const start = Date.UTC(d.getUTCFullYear(), 0, 1);
  const today = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate());
  return Math.round((today - start) / 86400000) + 1;
}

/**
 * Sunrise or sunset at a place on the UTC calendar day of `date`, as a Date,
 * or null when the sun does not rise or set that day (never at 51°N).
 */
function sunEvent(date, lat, lon, rising) {
  const N = dayOfYear(date);
  const lngHour = lon / 15;
  const t = N + ((rising ? 6 : 18) - lngHour) / 24;
  const M = 0.9856 * t - 3.289;
  let L = M + 1.916 * Math.sin(M * RAD) + 0.02 * Math.sin(2 * M * RAD) + 282.634;
  L = ((L % 360) + 360) % 360;
  let RA = Math.atan(0.91764 * Math.tan(L * RAD)) / RAD;
  RA = ((RA % 360) + 360) % 360;
  RA += Math.floor(L / 90) * 90 - Math.floor(RA / 90) * 90;
  RA /= 15;
  const sinDec = 0.39782 * Math.sin(L * RAD);
  const cosDec = Math.cos(Math.asin(sinDec));
  const cosH = (Math.cos(90.833 * RAD) - sinDec * Math.sin(lat * RAD)) / (cosDec * Math.cos(lat * RAD));
  if (cosH > 1 || cosH < -1) return null;
  let H = rising ? 360 - Math.acos(cosH) / RAD : Math.acos(cosH) / RAD;
  H /= 15;
  const T = H + RA - 0.06571 * t - 6.622;
  const UT = (((T - lngHour) % 24) + 24) % 24;
  const base = Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate());
  return new Date(base + UT * 3600000);
}

/** 'day' or 'night' at a place at a moment. */
function phaseAt(card, now = new Date()) {
  const rise = sunEvent(now, card.lat, card.lon, true);
  const set = sunEvent(now, card.lat, card.lon, false);
  if (!rise || !set) return 'day';
  return now >= rise && now < set ? 'day' : 'night';
}

/**
 * Which phase a venue's look is in now: 'day', 'night', or null for a look
 * with no day/night card (it keeps its one look).
 */
function phaseFor(look, now = new Date()) {
  const card = look && look.card;
  if (!card || !card.day || !card.night || !Number.isFinite(card.lat) || !Number.isFinite(card.lon)) return null;
  return phaseAt(card, now);
}

/** The next sunrise or sunset after `now` at a place. */
function nextChange(card, now = new Date()) {
  const times = [];
  for (let d = -1; d <= 2; d++) {
    const day = new Date(now.getTime() + d * 86400000);
    for (const rising of [true, false]) {
      const t = sunEvent(day, card.lat, card.lon, rising);
      if (t && t > now) times.push(t);
    }
  }
  times.sort((a, b) => a - b);
  return times[0] || new Date(now.getTime() + 6 * 3600000);
}

/**
 * Keeps every venue's cards in step with the sun, for as long as the server
 * runs. `onChange(slug, look, phase)` is called a minute after each sunrise
 * or sunset (the minute's slack makes sure phaseFor() already says the new
 * phase when the phones come back for their cards). Returns a stop function.
 *
 * One timer per venue; a timer is never set further than six hours ahead, so
 * a sleeping laptop or a clock change cannot leave a card a day out.
 */
function startSchedule({ looks, onChange, now = () => new Date(), log = console }) {
  const timers = new Map();
  let stopped = false;

  function arm(slug, look) {
    if (stopped) return;
    const at = now();
    const next = nextChange(look.card, at);
    const wait = Math.min(next - at + 60000, 6 * 3600000);
    const phase = phaseFor(look, at);
    const timer = setTimeout(async () => {
      const current = phaseFor(look, now());
      if (current !== phase) {
        try {
          await onChange(slug, look, current);
        } catch (e) {
          log.error(`[wallet] day/night change for ${slug} failed:`, e.message);
        }
      }
      arm(slug, look);
    }, Math.max(wait, 1000));
    if (timer.unref) timer.unref();
    timers.set(slug, timer);
  }

  for (const [slug, look] of Object.entries(looks)) {
    if (phaseFor(look)) arm(slug, look);
  }
  return () => {
    stopped = true;
    for (const t of timers.values()) clearTimeout(t);
    timers.clear();
  };
}

module.exports = { sunEvent, phaseAt, phaseFor, nextChange, startSchedule };
