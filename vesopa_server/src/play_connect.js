/**
 * Connect with Vesopa on play.vesopa.com (owner, 2026-12-22): the same connect
 * page a code opens, for somebody who signs in with their Vesopa account
 * instead of fetching a code from the till.
 *
 *   GET  /connect/vesopa   off to auth.vesopa.com
 *   GET  /connect/callback back again
 *   GET  /connect/venue    which venue, when there are several
 *   POST /connect/venue    that one
 *
 * It ends by making an ordinary link code (play.js) for the venue and opening
 * /connect with it, so nothing after this point is new: the code names one
 * venue, for 15 minutes, and cannot do anything a till's code could not.
 *
 * Who may do it is Alexa's rule (alexa_link.js): a confirmed address, a login
 * that may sign in, a role that may connect the venue's music, and a venue that
 * is theirs, asked again when they choose. State and PKCE are vesopa_oidc.js's;
 * a cookie of this page's own ties the trip to the browser that began it. No
 * session outlives the choice, and none is shared with the back office.
 *
 * It signs in as Vesopa Play's own application in Vesopa Auth, with its name and
 * logo (vesopa_auth/scripts/play-client.js). Until its id and secret are in .env
 * (the "Go - server" workflow makes them) the button is not shown.
 */
'use strict';

const express = require('express');
const { shell, esc, hostOf, PLAY_HOST, MARK } = require('./play_site');
const { createClient } = require('./vesopa_oidc');
const { sitesToConnect, signedIn, random, same } = require('./alexa_link');

const COOKIE = 'vesopa_play_connect';
const TRIP_MS = 10 * 60000; // as long as Vesopa Auth's answer is waited for
const MAX_TRIPS = 5000;

const OTHER = '/connect/vesopa?as=other'; // asks Vesopa Auth which account

const sorryPage = (text, other) => shell('Connect with Vesopa · Vesopa Play', `${MARK}<h1>That did not work</h1><p>${esc(text)}</p>
<p class="row"><a class="btn main" href="${other ? OTHER : '/connect/vesopa'}">${other ? 'Use another account' : 'Try again'}</a><a class="btn ghost" href="/#connect">Use a code instead</a></p>`);

/** Each venue is a button: one press and it is chosen. A long list can be searched. */
function venuePage({ user, sites, csrf }) {
  return shell('Choose your venue · Vesopa Play', `${MARK}<h1>Which venue?</h1><p>Choose the venue whose music you want to connect.</p>
${sites.length > 8 ? '<label for="find">Find a venue</label><input class="find" id="find" type="search" autocomplete="off">' : ''}
<form method="post" action="/connect/venue"><input type="hidden" name="csrf" value="${esc(csrf)}"><ul class="venues">${sites.map((s) => `<li><button name="site" value="${esc(s.id)}" data-no-tr>${esc(s.name)}</button></li>`).join('')}</ul></form>
<div class="end"><span class="muted">Signed in as ${esc(user.email)}</span><a class="btn ghost" href="${OTHER}">Use another account</a></div>`, {
    script: sites.length > 8 ? `<script>document.getElementById('find').oninput=function(e){var q=e.target.value.trim().toLowerCase();document.querySelectorAll('.venues li').forEach(function(li){li.hidden=li.textContent.toLowerCase().indexOf(q)<0})}</script>` : '',
  });
}

const playClient = () => createClient({
  label: 'play',
  clientId: process.env.VESOPA_AUTH_PLAY_CLIENT_ID || '',
  clientSecret: process.env.VESOPA_AUTH_PLAY_CLIENT_SECRET || '',
  redirectUri: `https://${PLAY_HOST}/connect/callback`,
});

function connectRoutes({ pool, svc, client = playClient(), find, sitesOf = sitesToConnect, now = () => Date.now() }) {
  const router = express.Router();
  const form = express.urlencoded({ extended: false, limit: '4kb' });
  const { readCookie } = require('./bo_cookie');
  const { limiter } = require('./public_limits');
  const trips = new Map(); // by cookie; a restart asks people to sign in again
  const mayStart = limiter(60, 10 * 60000);

  const open = (res, trip) => {
    for (const [k, t] of trips) if (now() > t.until || trips.size >= MAX_TRIPS) trips.delete(k); else break;
    const id = random();
    trips.set(id, { until: now() + TRIP_MS, csrf: random(), ...trip });
    // Lax: it must come back with the return from auth.vesopa.com.
    res.append('Set-Cookie', `${COOKIE}=${id}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=${TRIP_MS / 1000}`);
  };
  const current = (req) => {
    const id = readCookie(req, COOKIE);
    const t = id && trips.get(id);
    return t && now() < t.until ? { ...t, id } : null;
  };
  const forget = (res, id) => {
    trips.delete(id);
    res.append('Set-Cookie', `${COOKIE}=; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=0`);
  };
  const send = (res, status, html) => res.status(status).set({
    'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer', 'X-Frame-Options': 'DENY', 'X-Content-Type-Options': 'nosniff',
  }).type('html').send(html);
  const sorry = (res, status, text) => send(res, status, sorryPage(text, status === 403));
  const goTo = (res, to) => res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' }).redirect(303, to);
  const only = (fn) => async (req, res, next) => {
    if (hostOf(req) !== PLAY_HOST) return next();
    try { return await fn(req, res, next); } catch (e) {
      console.error('[play] connect with Vesopa', e);
      return sorry(res, 500, 'Something went wrong. Try again in a moment.');
    }
  };

  /** Their venues now, or null once it has said no. */
  const venues = async (res, user) => {
    const { sites, refused } = await sitesOf(pool, user);
    if (!refused && sites.length) return sites;
    sorry(res, 403, refused ? "Your role does not include connecting the venue's music. Ask a manager to do this." : 'This login has no active venue to connect.');
    return null;
  };
  const connect = async (res, user, site) => {
    const { code } = await svc.createLink(site.contact_email, user.email);
    console.log(`[play] ${user.email} connects ${site.name} (${site.id}) from ${PLAY_HOST}`);
    return goTo(res, `/connect?code=${encodeURIComponent(code)}`);
  };

  router.get('/connect/vesopa', only((req, res, next) => mayStart(req, res, next)), only((req, res) => {
    if (!client.enabled) return sorry(res, 503, 'Signing in here is not switched on yet.');
    const { url, state } = client.begin({ select: req.query.as === 'other' });
    open(res, { state });
    return goTo(res, url);
  }));

  router.get('/connect/callback', only(async (req, res) => {
    const state = String(req.query.state || '');
    // The browser that began is the one that ends.
    const trip = current(req);
    if (!trip || !trip.state || !same(trip.state, state)) return sorry(res, 400, 'That took too long, or it was opened in another browser.');
    forget(res, trip.id);
    const r = await signedIn(pool, client, req.query, find);
    if (r.error) return sorry(res, r.status, r.error);
    const sites = await venues(res, r.user);
    if (!sites) return undefined;
    if (sites.length === 1) return connect(res, r.user, sites[0]);
    open(res, { user: r.user });
    return goTo(res, '/connect/venue');
  }));

  router.get('/connect/venue', only(async (req, res) => {
    const trip = current(req);
    if (!trip || !trip.user) return goTo(res, '/connect/vesopa');
    const sites = await venues(res, trip.user);
    return sites && send(res, 200, venuePage({ ...trip, sites }));
  }));

  router.post('/connect/venue', form, only(async (req, res) => {
    const trip = current(req);
    const b = req.body || {};
    if (!trip || !trip.user) return goTo(res, '/connect/vesopa');
    if (!same(b.csrf || '', trip.csrf)) return sorry(res, 403, 'Open this page again and retry.');
    const sites = await venues(res, trip.user);
    if (!sites) return undefined;
    const site = sites.find((s) => String(s.id) === String(b.site));
    if (!site) return sorry(res, 403, 'That venue is not one you can manage.');
    forget(res, trip.id);
    return connect(res, trip.user, site);
  }));

  return { router, enabled: Boolean(client.enabled) };
}

module.exports = { connectRoutes };
