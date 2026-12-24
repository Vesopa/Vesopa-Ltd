/**
 * UK postcodes to a map position, and the distance between two positions.
 *
 * For delivery (src/delivery.js): is this customer inside the venue's radius?
 * The owner chose postcodes.io (2026-12-12): open UK government data (ONS
 * Postcode Directory), no key, no account. Only the postcode is ever sent,
 * never a name, a phone number or a house.
 *
 * A postcode that does not exist is `null`. A lookup that could not be made
 * (the service down, too slow) THROWS, so the caller can say "try again"
 * rather than "we do not deliver to you", which would be untrue.
 */
'use strict';

const BASE = process.env.POSTCODES_API || 'https://api.postcodes.io';
const TIMEOUT_MS = 6000;

// The shape of a full UK postcode, spaces optional (BS 7666), plus GIR 0AA.
const SHAPE = /^(GIR ?0AA|[A-PR-UWYZ][A-HK-Y]?[0-9][0-9A-HJKMNPR-Y]? ?[0-9][ABD-HJLNP-UW-Z]{2})$/i;

/** "sa84eg" -> "SA8 4EG"; null when it is not shaped like a postcode. */
function normalise(raw) {
  const s = String(raw || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (s.length < 5 || s.length > 7) return null;
  const pc = s.slice(0, -3) + ' ' + s.slice(-3);
  return SHAPE.test(pc) ? pc : null;
}

// Postcodes do not move: a day in memory spares the service and the customer.
const cache = new Map();
const CACHE_MAX = 5000;
const CACHE_MS = 24 * 60 * 60 * 1000;

let fetchImpl = (...a) => fetch(...a);

/** { postcode, lat, lng } for a real postcode, null for one that is not. */
async function lookup(raw) {
  const pc = normalise(raw);
  if (!pc) return null;
  const hit = cache.get(pc);
  if (hit && Date.now() - hit.at < CACHE_MS) return hit.value;

  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), TIMEOUT_MS);
  let res;
  try {
    res = await fetchImpl(BASE + '/postcodes/' + encodeURIComponent(pc), {
      signal: ctl.signal,
      headers: { accept: 'application/json' },
    });
  } catch (e) {
    throw new Error('postcode lookup failed: ' + (e.name === 'AbortError' ? 'timed out' : e.message));
  } finally {
    clearTimeout(timer);
  }
  let value;
  if (res.status === 404) {
    value = null;
  } else if (res.ok) {
    const body = await res.json().catch(() => null);
    const r = body && body.result;
    if (!r || typeof r.latitude !== 'number' || typeof r.longitude !== 'number') {
      // A real postcode with no position (a few new or non-geographic ones):
      // it cannot be measured, so it cannot be promised a delivery.
      value = null;
    } else {
      value = { postcode: r.postcode || pc, lat: r.latitude, lng: r.longitude };
    }
  } else {
    throw new Error('postcode lookup failed: HTTP ' + res.status);
  }
  if (cache.size >= CACHE_MAX) cache.delete(cache.keys().next().value);
  cache.set(pc, { at: Date.now(), value });
  return value;
}

/** Straight-line distance in metres between two positions (haversine). */
function distanceM(lat1, lng1, lat2, lng2) {
  const R = 6371000;
  const rad = (d) => (d * Math.PI) / 180;
  const dLat = rad(lat2 - lat1);
  const dLng = rad(lng2 - lng1);
  const a = Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(lat1)) * Math.cos(rad(lat2)) * Math.sin(dLng / 2) ** 2;
  return Math.round(2 * R * Math.asin(Math.min(1, Math.sqrt(a))));
}

module.exports = {
  normalise,
  lookup,
  distanceM,
  // For tests: answer lookups without the network.
  _setFetch(fn) { fetchImpl = fn; cache.clear(); },
};
