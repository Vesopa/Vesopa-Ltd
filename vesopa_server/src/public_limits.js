'use strict';
/**
 * Rate limits on the public ordering and account routes (the Scrum V Express
 * launch review, 2026-12-17): password guessing, account sign-ups and a flood
 * of fake orders to a venue's tills and kitchen screens were all unlimited.
 *
 * Per address (behind the proxy: `trust proxy` is set in server.js), and per
 * address + email for sign-in. Generous enough for a busy café's customers on
 * one Wi-Fi; a script hits them within seconds. Mounted in server.js ahead of
 * the routes it guards; each one passes straight through when under its limit.
 */
const express = require('express');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');

function limiter(limit, windowMs, key) {
  return rateLimit({
    windowMs,
    limit,
    standardHeaders: 'draft-8',
    legacyHeaders: false,
    keyGenerator: (req) => ipKeyGenerator(req.ip || '') + (key ? `|${key(req)}` : ''),
    message: { error: 'Too many tries. Wait a few minutes and try again.' },
  });
}

const MIN = 60 * 1000;

/**
 * Placing an order twice because the answer to the first was lost.
 *
 * The app sends an `Idempotency-Key` with every order (a fresh one per
 * checkout, the same one on a retry). A second request with a key this server
 * has already answered with success gets that same answer back and no second
 * order; one that arrives while the first is still being placed waits for it.
 * A failure is forgotten, so a retry after a real error runs again.
 *
 * Held in memory for a day: the server runs as one process (ecosystem.config.cjs,
 * fork mode, one instance), and a key outliving a restart is not needed for a
 * retry that happens seconds later. Without the header nothing changes.
 */
const DAY = 24 * 60 * MIN;
const answered = new Map();

function idempotent() {
  return (req, res, next) => {
    const key = String(req.get('Idempotency-Key') || '').trim();
    if (!key || key.length > 100) return next();
    const id = `${ipKeyGenerator(req.ip || '')}|${req.originalUrl}|${key}`;
    const now = Date.now();
    for (const [k, v] of answered) {
      if (now - v.at < DAY) break;
      answered.delete(k);
    }
    const seen = answered.get(id);
    if (seen) {
      return seen.done.then((r) => {
        if (!r) return next();
        res.set('Idempotent-Replayed', 'true');
        res.status(r.status).json(r.body);
      }, next);
    }
    let settle;
    const entry = { at: now, done: new Promise((resolve) => { settle = resolve; }) };
    answered.set(id, entry);
    const json = res.json.bind(res);
    res.json = (body) => {
      if (res.statusCode >= 200 && res.statusCode < 300) {
        settle({ status: res.statusCode, body });
      } else {
        answered.delete(id);
        settle(null);
      }
      return json(body);
    };
    res.on('close', () => {
      if (answered.get(id) === entry && !res.writableFinished) {
        answered.delete(id);
        settle(null);
      }
    });
    next();
  };
}

function publicLimits() {
  const router = express.Router();
  const email = (req) => String((req.body && req.body.email) || '').trim().toLowerCase().slice(0, 190);
  router.post('/api/public/dinein/account/login', limiter(10, 15 * MIN, email));
  router.post('/api/public/dinein/account/register', limiter(10, 60 * MIN));
  router.post('/api/public/dinein/account/delete', limiter(20, 15 * MIN));
  const orders = [limiter(30, 10 * MIN), idempotent()];
  router.post('/api/public/dinein/venue/:slug/order', orders);
  router.post('/api/public/dinein/table/:publicId/order', orders);
  router.post('/api/public/dinein/venue/:slug/delivery/order', orders);
  const groups = limiter(30, 10 * MIN);
  router.post('/api/public/dinein/venue/:slug/group', groups);
  router.post('/api/public/dinein/group/:code/join', groups);
  return router;
}

module.exports = { publicLimits, idempotent, limiter };
