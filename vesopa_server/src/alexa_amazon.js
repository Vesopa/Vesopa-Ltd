/**
 * Amazon's half of connecting Alexa from our own app or page ("link from your
 * application or website"): the person agrees at Amazon, and this server
 * enables the Vesopa Play skill on their account with a code of its own
 * (alexa_link.js). Nobody signs in to Vesopa again or looks for the skill.
 *
 * Used by Vesopa Go (startInGo and finishInGo below) and play.vesopa.com/alexa
 * (alexa_site.js).
 *
 *   POST /till/play/alexa/connect   { app, web, state }: `app` is Amazon's
 *        address for the Alexa app, which asks "Link Vesopa Play?" there, as it
 *        does for Spotify; `web` is Login with Amazon, for a phone without it
 *   POST /till/play/alexa/finish    { state, code }: what Amazon gave back
 *
 * Both of Amazon's pages come back to play.vesopa.com/alexa/app, which is Go.
 * A finish counts only from the venue that started it, so a link somebody else
 * sends connects nothing.
 *
 * PKCE, so Amazon's token call needs no client secret: ALEXA_CLIENT_SECRET is
 * sent when it is there. Amazon's token is used once and not kept.
 */
'use strict';

const crypto = require('crypto');
const { PLAY_HOST } = require('./play_site');
const { parseSkills } = require('./alexa_skills');

const GO_RETURN = `https://${PLAY_HOST}/alexa/app`;
const SCOPE = 'alexa::skills:account_linking';
const TRIP_MS = 15 * 60000;
const MAX_TRIPS = 2000;
// Europe first; an account in another region answers at its own address.
const REGIONS = ['https://api.eu.amazonalexa.com', 'https://api.amazonalexa.com', 'https://api.fe.amazonalexa.com'];

const random = () => crypto.randomBytes(32).toString('base64url');
const s256 = (v) => crypto.createHash('sha256').update(String(v)).digest('base64url');
const err = (message, status) => Object.assign(new Error(message), { status });

const NOT_ON = 'Connecting Alexa is not switched on at Amazon yet. Link an Echo with a code instead.';
const NOT_DONE = 'Amazon did not finish connecting. Try again, or link an Echo with a code.';

function createAmazon({
  accounts, skillId, fetchImpl = fetch, now = () => Date.now(), log = console,
  // The skill's own "Alexa Client Id" (console, Account linking). It is in every
  // address Amazon is opened with, so it is not a secret.
  id = process.env.ALEXA_CLIENT_ID || 'amzn1.application-oa2-client.397c0c1db99f42f6ac89311908f0824b',
  secret = process.env.ALEXA_CLIENT_SECRET || '',
  stage = process.env.ALEXA_SKILL_STAGE || 'development',
  linking = Boolean(process.env.ALEXA_LINK_CLIENT_SECRET),
}) {
  const skill = (parseSkills(skillId).find((s) => s.first) || {}).id || ''; // Vesopa Play, which has account linking
  const ready = Boolean(id && skill && linking);
  const trips = new Map(); // one per connection under way; a restart loses only those

  /** Amazon's two addresses for one request to agree. */
  function ask(redirect, state, verifier) {
    const q = { client_id: id, scope: SCOPE, response_type: 'code', redirect_uri: redirect, state, code_challenge: s256(verifier), code_challenge_method: 'S256' };
    return {
      web: `https://www.amazon.com/ap/oa?${new URLSearchParams(q)}`,
      app: `https://alexa.amazon.com/spa/skill-account-linking-consent?${new URLSearchParams({ fragment: 'skill-account-linking-consent', skill_stage: stage, ...q })}`,
    };
  }

  /** Enables the skill on the account that agreed, linked to `office`. The reason when it fails. */
  async function enable({ code, verifier, redirect, office, by }) {
    const t = await fetchImpl('https://api.amazon.com/auth/o2/token', {
      method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, signal: AbortSignal.timeout(12000),
      body: new URLSearchParams({ grant_type: 'authorization_code', code, client_id: id, ...(secret ? { client_secret: secret } : {}), code_verifier: verifier, redirect_uri: redirect }).toString(),
    });
    const got = await t.json().catch(() => ({}));
    if (!t.ok || !got.access_token) return `Amazon's token answer was ${t.status} ${String(got.error || '').slice(0, 60)}`.trim();
    const ours = random();
    const authCode = await accounts.grant(office, by, redirect, s256(ours));
    const tried = [];
    for (const host of REGIONS) {
      // One at a time: the code works once.
      const r = await fetchImpl(`${host}/v1/users/~current/skills/${skill}/enablement`, {
        method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${got.access_token}` }, signal: AbortSignal.timeout(20000),
        body: JSON.stringify({ stage, accountLinkRequest: { redirectUri: redirect, authCode, authCodeVerifier: ours, type: 'AUTH_CODE' } }),
      });
      if (r.ok) return null;
      const e = await r.json().catch(() => ({}));
      tried.push(`${new URL(host).host} ${r.status} ${String(e.message || e.code || '').replace(/\s+/g, ' ').slice(0, 160)}`);
    }
    return tried.join('; ');
  }

  function startInGo(office, by) {
    if (!ready) throw err(NOT_ON, 503);
    for (const [k, t] of trips) if (now() - t.at > TRIP_MS || trips.size >= MAX_TRIPS) trips.delete(k); else break;
    const state = random();
    const verifier = random();
    trips.set(state, { office, by, verifier, at: now() });
    return { ...ask(GO_RETURN, state, verifier), state };
  }

  async function finishInGo(office, body) {
    const state = String((body && body.state) || '');
    const trip = trips.get(state);
    if (!trip || trip.office !== office || now() - trip.at > TRIP_MS) throw err('That took too long. Tap Connect Alexa again.', 400);
    trips.delete(state); // one answer
    if (!body.code) return { connected: false };
    const problem = await enable({ code: String(body.code), verifier: trip.verifier, redirect: GO_RETURN, office, by: trip.by })
      .catch((e) => e.message);
    if (problem) {
      log.warn(`[alexa] connect from Vesopa Go: ${problem}`);
      throw err(NOT_DONE, 502);
    }
    if (log.log) log.log(`[alexa] ${trip.by || 'Vesopa Go'} connected Alexa from Vesopa Go`);
    return { connected: true };
  }

  return { ready, ask, enable, startInGo, finishInGo };
}

module.exports = { createAmazon, GO_RETURN };
