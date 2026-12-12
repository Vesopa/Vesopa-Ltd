/**
 * Can this address's domain receive email at all? (owner, 2026-12-12)
 *
 * A code was mailed to joni.dnj@onzap.uk (a typo for onzep.uk): accepted by
 * our relay, delivered nowhere, and the person was left waiting. Before a code
 * or an invitation is sent, the domain must have a mail server: an MX record,
 * or failing that an address record (RFC 5321's implicit MX).
 *
 *   true   it can receive mail
 *   false  the domain does not exist, or has neither MX nor address records
 *   null   DNS did not answer in time: unknown, and never a reason to refuse
 *
 * Answers are kept for an hour.
 */
'use strict';

const dns = require('dns').promises;

const cache = new Map(); // domain -> { at, value }
const HOUR = 3600e3;
const NO_DOMAIN = new Set(['ENOTFOUND', 'ENODATA', 'NXDOMAIN', 'ESERVFAIL_NONE']);

function withTimeout(promise, ms) {
  let t;
  return Promise.race([
    promise.finally(() => clearTimeout(t)),
    new Promise((_, reject) => { t = setTimeout(() => reject(Object.assign(new Error('timeout'), { code: 'ETIMEOUT' })), ms); }),
  ]);
}

async function lookup(domain, resolver) {
  try {
    const mx = await withTimeout(resolver.resolveMx(domain), 3000);
    // A "null MX" (RFC 7505: one record, exchange ".") says the domain takes no mail.
    if (mx.length === 1 && (!mx[0].exchange || mx[0].exchange === '.')) return false;
    if (mx.length) return true;
  } catch (e) {
    if (!NO_DOMAIN.has(e.code)) return null;
    if (e.code === 'ENOTFOUND') return false;
  }
  for (const kind of ['resolve4', 'resolve6']) {
    try {
      const a = await withTimeout(resolver[kind](domain), 3000);
      if (a.length) return true;
    } catch (e) {
      if (!NO_DOMAIN.has(e.code)) return null;
    }
  }
  return false;
}

async function canReceiveMail(email, { resolver = dns, now = Date.now() } = {}) {
  const domain = String(email || '').split('@').pop().toLowerCase();
  if (!domain) return false;
  const hit = cache.get(domain);
  if (hit && now - hit.at < HOUR) return hit.value;
  const value = await lookup(domain, resolver);
  if (value !== null) cache.set(domain, { at: now, value });
  return value;
}

/** The sentence a person sees when their address's domain takes no mail. */
const noMailMessage = (email) => {
  const domain = String(email || '').split('@').pop();
  return `We could not find a mail server for ${domain}. Check the address for a typo.`;
};

module.exports = { canReceiveMail, noMailMessage, _cache: cache };
