'use strict';

/**
 * Rough taka rates for the pay page's "≈ $ · £ · €" line (owner, 2026-12-12:
 * "Usd, gbp, euro support but stay in bdt"). Display only: every payment is
 * charged in BDT. Fetched at most every six hours; on any failure the page
 * simply shows no conversion (never a stale guess older than two days).
 */
const SOURCE = () => process.env.FX_RATES_URL || 'https://open.er-api.com/v6/latest/BDT';
const WANT = ['USD', 'GBP', 'EUR'];
let cache = null; // { rates, at }
let inflight = null;

async function refresh(fetchImpl) {
  const r = await fetchImpl(SOURCE(), { signal: AbortSignal.timeout(6000) });
  if (!r.ok) throw new Error(`rates ${r.status}`);
  const j = await r.json();
  const src = j && (j.rates || j.conversion_rates);
  const rates = {};
  for (const c of WANT) if (src && Number(src[c]) > 0) rates[c] = Number(src[c]);
  if (!Object.keys(rates).length) throw new Error('no rates');
  cache = { rates, at: Date.now() };
  return rates;
}

/** { USD, GBP, EUR } per 1 BDT, or null. Never throws; never waits long. */
async function bdtRates({ fetchImpl = fetch } = {}) {
  const fresh = cache && Date.now() - cache.at < 6 * 3600e3;
  if (fresh) return cache.rates;
  if (!inflight) inflight = refresh(fetchImpl).catch(() => null).finally(() => { inflight = null; });
  const got = await Promise.race([inflight, new Promise((r) => setTimeout(() => r(null), 1500))]);
  if (got) return got;
  return cache && Date.now() - cache.at < 48 * 3600e3 ? cache.rates : null;
}

module.exports = { bdtRates };
