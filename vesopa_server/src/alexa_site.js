/**
 * play.vesopa.com/alexa: connect Alexa to a venue and manage its Echos, from
 * any browser (owner, 2026-12-22: "from play.vesopa.com we can connect and
 * manage as well").
 *
 *   GET  /alexa           the venue's Amazon accounts and Echos
 *   GET  /alexa/start     sign in with Vesopa, as Alexa's own application
 *   GET  /alexa/callback  ... and back (on play.vesopa.com)
 *   POST /alexa/do        connect, disconnect, unlink, rename, change a screen,
 *                         sign out
 *   GET  /alexa/return    back from Amazon after Connect
 *   GET  /alexa/app       the address the Alexa app gives a phone that has
 *                         Vesopa Go: Go opens at Allow (loyalty_host.js names
 *                         it to iOS and Android). Any other browser is sent to
 *                         the ordinary page, with everything Amazon asked.
 *
 * Connect is Amazon's "link from your application or website": the person
 * agrees at Amazon, and this server enables the skill on their account with a
 * code of its own (alexa_link.js), so nobody has to find the skill in the Alexa
 * app. It needs ALEXA_CLIENT_ID and ALEXA_CLIENT_SECRET (Alexa console, Account
 * linking, "Alexa Client Id"); without them the page gives the steps for the
 * Alexa app. Amazon's token is used once and not kept.
 *
 * What a person may do is asked again on every request: their role must allow
 * connecting the venue's music, and the venue must be one of theirs.
 */
'use strict';

const crypto = require('crypto');
const express = require('express');
const { PLAY_HOST, hostOf } = require('./play_site');
const { introPage, managePage, siteSorry } = require('./alexa_pages');
const { random, same, s256 } = require('./alexa_link');

const COOKIE = 'vesopa_play_alexa';
const SIGN_IN_MS = 15 * 60000;
const SESSION_MS = 60 * 60000;
const MAX_SESSIONS = 5000;
const RETURN = `https://${PLAY_HOST}/alexa/return`;
// Europe first; an account in another region answers at its own address.
const REGIONS = ['https://api.eu.amazonalexa.com', 'https://api.amazonalexa.com', 'https://api.fe.amazonalexa.com'];
function siteRoutes({ pool, svc, client, signedIn, sitesOf, now = () => Date.now(), fetchImpl = fetch,
  amazon = { id: process.env.ALEXA_CLIENT_ID || '', secret: process.env.ALEXA_CLIENT_SECRET || '' },
  stage = process.env.ALEXA_SKILL_STAGE || 'development' }) {
  const router = express.Router();
  const form = express.urlencoded({ extended: false, limit: '16kb' });
  const { readCookie } = require('./bo_cookie');
  const { limiter } = require('./public_limits');
  const sessions = new Map(); // a restart signs people out of this page only
  const skill = String(svc.skillId || '').split(',')[0].trim();
  const canConnect = Boolean(amazon.id && amazon.secret && skill);

  const open = (res, extra) => {
    for (const [k, s] of sessions) if (now() > s.until || sessions.size >= MAX_SESSIONS) sessions.delete(k);
    const id = random();
    const ms = extra.user ? SESSION_MS : SIGN_IN_MS;
    sessions.set(id, { until: now() + ms, csrf: random(), ...extra });
    res.append('Set-Cookie', `${COOKIE}=${id}; Path=/alexa; HttpOnly; Secure; SameSite=Lax; Max-Age=${ms / 1000}`);
    return id;
  };
  const current = (req) => {
    const id = readCookie(req, COOKIE);
    const s = id ? sessions.get(id) : null;
    return s && now() < s.until ? { id, ...s, keep: s } : null;
  };
  const send = (res, status, html) => res.status(status).set({
    'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Frame-Options': 'DENY', 'X-Content-Type-Options': 'nosniff',
  }).type('html').send(html);
  const sorry = (res, status, text) => send(res, status, siteSorry(text));
  const only = (fn) => async (req, res, next) => {
    if (hostOf(req) !== PLAY_HOST) return req.method === 'GET' && req.path === '/alexa' ? res.redirect(302, `https://${PLAY_HOST}/alexa`) : next();
    try { return await fn(req, res); } catch (e) {
      console.error('[alexa] play.vesopa.com', e);
      return sorry(res, 500, 'Something went wrong. Try again in a moment.');
    }
  };

  router.get('/alexa', only(async (req, res) => {
    const s = current(req);
    if (!s || !s.user) return send(res, 200, introPage());
    const { sites, refused } = await sitesOf(pool, s.user);
    if (refused || !sites.length) return sorry(res, 403, refused ? "Your role does not include connecting the venue's music. Ask a manager to do this." : 'This login has no active venue to connect.');
    const site = sites.find((x) => String(x.id) === String(req.query.site)) || sites.find((x) => x.home) || sites[0];
    await svc.ensure();
    const [accounts, echos, look] = await Promise.all([svc.accounts.list(site.contact_email), svc.devices(site.contact_email), svc.looks(site.contact_email)]);
    return send(res, 200, managePage({ user: s.user, csrf: s.csrf, sites, site, accounts, echos, canConnect, done: req.query.done, ...look }));
  }));

  router.get('/alexa/app', only((req, res) => {
    const i = req.originalUrl.indexOf('?');
    return res.set('Cache-Control', 'no-store').redirect(302, `https://backoffice.vesopaepos.com/alexa/link${i < 0 ? '' : req.originalUrl.slice(i)}`);
  }));

  router.get('/alexa/start', limiter(60, 10 * 60000), only(async (req, res) => {
    if (!client.enabled) return sorry(res, 503, 'Signing in here is not switched on yet.');
    const returnTo = open(res, {});
    return res.set('Cache-Control', 'no-store').redirect(303, client.begin({ returnTo }).url);
  }));

  router.get('/alexa/callback', only(async (req, res) => {
    const s = current(req);
    const r = await signedIn(pool, client, req.query);
    if (r.error) return sorry(res, r.status, r.error);
    // The browser that began is the one that ends.
    if (!s || s.user || !same(s.id, r.returnTo)) return sorry(res, 400, 'That took too long, or it was opened in another browser.');
    sessions.delete(s.id);
    open(res, { user: r.user });
    return res.set('Cache-Control', 'no-store').redirect(303, '/alexa');
  }));

  router.post('/alexa/do', form, only(async (req, res) => {
    const s = current(req);
    const b = req.body || {};
    if (!s || !s.user) return res.redirect(303, '/alexa');
    if (!same(b.csrf || '', s.csrf)) return sorry(res, 403, 'Open this page again and retry.');
    if (b.act === 'signout') { sessions.delete(s.id); return res.redirect(303, '/alexa'); }
    const { sites, refused } = await sitesOf(pool, s.user);
    const site = !refused && sites.find((x) => String(x.id) === String(b.site));
    if (!site) return sorry(res, 403, 'That venue is not one you can manage.');
    const office = site.contact_email;
    if (b.act === 'connect' && canConnect) {
      s.keep.connect = { state: random(), office, site: site.id };
      return res.redirect(303, `https://www.amazon.com/ap/oa?${new URLSearchParams({ client_id: amazon.id, scope: 'alexa::skills:account_linking', response_type: 'code', redirect_uri: RETURN, state: s.keep.connect.state })}`);
    }
    if (b.act === 'disconnect') await svc.disconnect(office, b.id);
    else if (b.act === 'unlink') await svc.unlink(office, b.id);
    else if (b.act === 'role') await svc.setRole(office, b.id, String(b.role));
    else if (b.act === 'settings') await svc.saveSettings(office, { look: b.look, motion: b.motion === '1', adverts: b.adverts === '1' });
    else if (b.act === 'name') await svc.rename(office, b.id, b.name);
    else return sorry(res, 400, 'Choose something to do.');
    console.log(`[alexa] ${s.user.email} ${b.act} at ${site.name} (${site.id}) from ${PLAY_HOST}`);
    return res.redirect(303, `/alexa?site=${encodeURIComponent(site.id)}&done=${b.act}`);
  }));

  /** Enables the skill on the Amazon account that just agreed, linked to `office`. */
  async function enable(amazonCode, office, by) {
    const t = await fetchImpl('https://api.amazon.com/auth/o2/token', {
      method: 'POST', headers: { 'content-type': 'application/x-www-form-urlencoded' }, signal: AbortSignal.timeout(12000),
      body: new URLSearchParams({ grant_type: 'authorization_code', code: amazonCode, client_id: amazon.id, client_secret: amazon.secret, redirect_uri: RETURN }).toString(),
    });
    const token = (await t.json().catch(() => ({}))).access_token;
    if (!t.ok || !token) return `Amazon's token answer was ${t.status}`;
    const verifier = random();
    const authCode = await svc.accounts.grant(office, by, RETURN, s256(verifier));
    const tried = [];
    for (const host of REGIONS) {
      // One at a time: the code works once.
      const r = await fetchImpl(`${host}/v1/users/~current/skills/${skill}/enablement`, {
        method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(20000),
        body: JSON.stringify({ stage, accountLinkRequest: { redirectUri: RETURN, authCode, authCodeVerifier: verifier, type: 'AUTH_CODE' } }),
      });
      if (r.ok) return null;
      const e = await r.json().catch(() => ({}));
      tried.push(`${new URL(host).host} ${r.status} ${String(e.message || e.code || '').replace(/\s+/g, ' ').slice(0, 160)}`);
    }
    return tried.join('; ');
  }

  router.get('/alexa/return', only(async (req, res) => {
    const s = current(req);
    const c = s && s.keep.connect;
    if (!c || !same(String(req.query.state || ''), c.state)) return sorry(res, 400, 'That took too long, or it was opened in another browser.');
    delete s.keep.connect;
    if (!req.query.code) return res.redirect(303, `/alexa?site=${encodeURIComponent(c.site)}`);
    const { sites, refused } = await sitesOf(pool, s.user);
    if (refused || !sites.some((x) => x.id === c.site && x.contact_email === c.office)) return sorry(res, 403, 'That venue is not one you can manage.');
    await svc.ensure();
    const problem = await enable(String(req.query.code), c.office, s.user.email);
    if (problem) {
      console.warn(`[alexa] connect from ${PLAY_HOST}: ${problem}`);
      return sorry(res, 502, 'Amazon did not finish connecting. You can also connect from the Alexa app: enable Vesopa Play there.');
    }
    console.log(`[alexa] ${s.user.email} connected site ${c.site} from ${PLAY_HOST}`);
    return res.redirect(303, `/alexa?site=${encodeURIComponent(c.site)}&done=connected`);
  }));

  return router;
}

module.exports = { siteRoutes };
