/**
 * The back office's session in a cookie the page cannot read (owner,
 * 2026-12-11: "Local browser shouldn't keep any sensitive information to
 * interact with servers").
 *
 * Before: the session JWT sat in localStorage (or sessionStorage), where any
 * script that ever ran on the page could read it and use it from anywhere
 * until it expired. Now the browser keeps it in `vesopa_bo`, a cookie that is
 *   HttpOnly   -- no script can read it;
 *   Secure     -- only over HTTPS;
 *   SameSite=Strict, host-only -- never sent by another site, nor by another
 *              vesopaepos.com address;
 * and the page holds the word "cookie" where the token used to be. Its
 * requests still say `Authorization: Bearer cookie`, so the dozens of routes
 * that read that header work unchanged: this module swaps the word for the
 * cookie's token on the way in, and only for a request the browser itself
 * says came from this same site (Sec-Fetch-Site, else Origin).
 *
 * Tills, Vesopa Go, kitchen screens and every other app keep sending their
 * own Bearer tokens; nothing here touches a request that carries a real one.
 *
 * On the way out, a session token returned to the back office (it says so
 * with `X-Vesopa-Request: 1`: sign-in, switching site) is put in the cookie
 * and replaced in the reply by "cookie". A session from before this change
 * is moved over once by POST /api/session/adopt; sign-out clears it with
 * POST /api/session/end.
 */
const jwt = require('jsonwebtoken');

const COOKIE = 'vesopa_bo';
const PLACEHOLDER = 'cookie';

function readCookie(req, name = COOKIE) {
  const raw = req.headers.cookie || '';
  for (const part of raw.split(';')) {
    const i = part.indexOf('=');
    if (i > 0 && part.slice(0, i).trim() === name) {
      try { return decodeURIComponent(part.slice(i + 1).trim()); } catch { return null; }
    }
  }
  return null;
}

/** Whether the browser says this request came from this very site. */
function sameSite(req) {
  const site = req.headers['sec-fetch-site'];
  if (site) return site === 'same-origin' || site === 'none';
  const origin = req.headers.origin;
  if (!origin) return req.method === 'GET' || req.method === 'HEAD';
  const proto = String(req.headers['x-forwarded-proto'] || req.protocol || 'https').split(',')[0].trim();
  return origin === `${proto}://${req.headers.host}`;
}

/** A back-office session (no `scope`), still in date; its claims, or null. */
function sessionClaims(token, secret) {
  try {
    const c = jwt.verify(String(token || ''), secret);
    return c && !c.scope ? c : null;
  } catch {
    return null;
  }
}

// "Keep me signed in" is issued a long token (server.js REMEMBER_TTL), an
// ordinary sign-in a working day's; the cookie follows the token.
const longLived = (c) => !!(c && c.exp && c.iat && c.exp - c.iat > 24 * 3600);

function setCookie(res, token, claims, { persist = true } = {}) {
  const parts = [`${COOKIE}=${encodeURIComponent(token)}`, 'Path=/', 'HttpOnly', 'Secure', 'SameSite=Strict'];
  // "Keep me signed in" off: a browser-session cookie, gone when the browser
  // closes, as sessionStorage was. On: until the token itself expires.
  if (persist && claims && claims.exp) {
    parts.push(`Max-Age=${Math.max(0, Math.floor(claims.exp - Date.now() / 1000))}`);
  }
  res.append('Set-Cookie', parts.join('; '));
}

function clearCookie(res) {
  res.append('Set-Cookie', `${COOKIE}=; Path=/; HttpOnly; Secure; SameSite=Strict; Max-Age=0`);
}

function cookieSession({ secret }) {
  return (req, res, next) => {
    // In: "Bearer cookie" from this site becomes the cookie's token. From
    // anywhere else, or with no cookie, the header is dropped, so the route
    // answers as it does for anyone not signed in.
    const auth = req.headers.authorization || '';
    if (auth === `Bearer ${PLACEHOLDER}`) {
      const t = readCookie(req);
      if (t && sameSite(req)) req.headers.authorization = `Bearer ${t}`;
      else delete req.headers.authorization;
    }

    // Out: a session token handed to the back office goes into the cookie.
    if (req.headers['x-vesopa-request'] === '1') {
      const json = res.json.bind(res);
      res.json = (body) => {
        if (body && typeof body === 'object' && typeof body.token === 'string' && body.token !== PLACEHOLDER) {
          const claims = sessionClaims(body.token, secret);
          if (claims) {
            setCookie(res, body.token, claims, { persist: longLived(claims) });
            body = { ...body, token: PLACEHOLDER };
          }
        }
        return json(body);
      };
    }
    next();
  };
}

function cookieRoutes({ secret, express }) {
  const router = express.Router();
  // A session from before the cookie: the page proves it holds it (its Bearer
  // header, from this site), and from then on keeps only the word.
  router.post('/session/adopt', express.json(), (req, res) => {
    const auth = req.headers.authorization || '';
    const claims = sameSite(req) && auth.startsWith('Bearer ') ? sessionClaims(auth.slice(7), secret) : null;
    if (!claims) return res.status(401).json({ error: 'Not signed in' });
    setCookie(res, auth.slice(7), claims, { persist: longLived(claims) });
    res.json({ ok: true, token: PLACEHOLDER });
  });
  router.post('/session/end', (req, res) => {
    clearCookie(res);
    res.json({ ok: true });
  });
  return router;
}

module.exports = { cookieSession, cookieRoutes, readCookie, sessionClaims, sameSite, setCookie, COOKIE, PLACEHOLDER };
