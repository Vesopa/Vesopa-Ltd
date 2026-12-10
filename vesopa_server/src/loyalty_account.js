/**
 * The other ways in, and the member's own account page.
 *
 * WHY THIS IS ITS OWN FILE
 *
 * loyalty_app.js already carries the card, the points, the news and the whole
 * back office half. Adding four sign-in methods and an account section to it
 * would have made one file nobody can hold in their head. The split is along
 * the seam that matters: loyalty_app.js is what a member HAS, this is how they
 * prove who they are and what they may change about themselves.
 *
 * It is handed the session helpers rather than rebuilding them, because a
 * second implementation of "mint a token" is a second thing to get wrong.
 *
 * EVERY ROUTE HERE CHECKS THE VENUE ALLOWS IT. A method being switched off in
 * the back office is not merely a button the app stops drawing — the app is
 * software on somebody's phone and cannot be trusted to have stopped drawing
 * it. Turning off passwords has to mean passwords stop working.
 */
const { callbackHost, venueHostOf } = require('./loyalty_host');

/*
 * A passkey belongs to the host the page was served from. A venue with its
 * own app host (member.pontardawerfc.com, loyalty_host.js) is its own relying
 * party there; everywhere else the shared one in loyalty_auth.js applies.
 *
 * ONE PASSKEY FOR THE CLUB'S WEBSITE AND ITS APPS (owner, 2026-10-25: "Web and
 * app both should use the same passkey ... register the passkey then in
 * pontardawerfc.com"). The relying party is the club's own domain, which the
 * members' site (a subdomain of it) may use, and so may the iPhone and Android
 * apps, named in pontardawerfc.com/.well-known/apple-app-site-association and
 * assetlinks.json (PontardaweRFC/website). The apps ask for their passkeys at
 * the members' host (VENUE_PASSKEY_API), so they get this party too.
 *   LOYALTY_RP_PARENTS  host=domain,...  (default the one below)
 */
const RP_PARENTS = Object.fromEntries(String(process.env.LOYALTY_RP_PARENTS || 'member.pontardawerfc.com=pontardawerfc.com')
  .split(',').map((p) => p.split('=').map((x) => x.trim())).filter(([h, d]) => h && d && h.endsWith(`.${d}`)));

function passkeyEnv(req) {
  const own = venueHostOf(req);
  if (!own) return process.env;
  const parent = RP_PARENTS[own];
  return parent
    ? { ...process.env, LOYALTY_RP_ID: parent, LOYALTY_WEBAUTHN_ORIGINS: `https://${own}` }
    : { ...process.env, LOYALTY_RP_ID: own, LOYALTY_WEBAUTHN_ORIGINS: '' };
}
const idtoken = require('./vesopa_idtoken');
const crypto = require('crypto');

const gate = require('./loyalty_members_only');
const express = require('express');

const auth = require('./loyalty_auth');
const social = require('./loyalty_social');
const { cleanPhone, postcoderSend, postcoderVerify } = require('./dinein_otp');
const firebasePhone = require('./firebase_phone');
const { passkeyProvider } = require('./passkey_providers');
const vesopaPasskeys = require('./vesopa_member_passkeys');
const loyaltyGuard = require('./loyalty_guard');

/** How long a texted code stands, matching the emailed one. */
const SMS_MINUTES = 10;
const SMS_PER_HOUR = 5;
// Tries at a texted code, across every code still live for the number (as the emailed code).
const SMS_TRIES = 5;

/**
 * What a member calls the device a session is on: "iPad", "iPhone",
 * "Safari on a Mac". The app says what it runs on in its User-Agent
 * ("Pontardawe RFC (iPad; iOS 26.0)", lib/data/api.dart); a browser's own
 * says enough to tell a phone from a computer. Null when it cannot tell.
 */
function deviceLabel(platform, userAgent) {
  const ua = String(userAgent || '');
  // The app's own: "VesopaLoyalty (iPad; iOS 26.0)" or
  // "VesopaLoyalty (Android; Samsung SM-S918B; Android 15)" -> "iPad · iOS 26.0",
  // "Samsung SM-S918B · Android 15" (owner, 2026-10-25: name the device properly).
  const own = ua.match(/VesopaLoyalty \(([^)]*)\)/);
  if (own && platform !== 'web') {
    const parts = own[1].split(';').map((s) => s.trim()).filter(Boolean);
    if (parts[0] === 'Android') parts.shift();
    if (parts.length >= 2) return parts.slice(0, 2).join(' · ').slice(0, 80);
  }
  const app = ua.match(/\((iPad|iPhone|iPod|Android[^;)]*|Windows)[;)]/);
  if (app && platform !== 'web') return app[1].startsWith('Android') ? 'Android phone or tablet' : app[1];
  if (platform !== 'web') return null;
  const device = /iPad/.test(ua) ? 'an iPad' : /iPhone/.test(ua) ? 'an iPhone' : /Android/.test(ua) ? 'Android'
    : /Macintosh/.test(ua) ? 'a Mac' : /Windows/.test(ua) ? 'Windows' : '';
  const browser = /Edg\//.test(ua) ? 'Edge' : /CriOS|Chrome\//.test(ua) ? 'Chrome' : /FxiOS|Firefox\//.test(ua) ? 'Firefox'
    : /Safari\//.test(ua) ? 'Safari' : 'A web browser';
  return device ? `${browser} on ${device}` : (browser === 'A web browser' ? null : browser);
}

/**
 * A passkey as the account page shows it: what it is called, where it lives
 * ("iCloud Keychain"), what it was added on ("iPhone"), and when.
 *
 * `kind` says which sign-in it belongs to: `venue` for one made for this
 * venue's own sign-in, `vesopa` for one on the member's Vesopa account.
 */
function passkeyRow(k) {
  const device = k.device || null;
  return {
    id: k.id,
    kind: 'venue',
    name: k.name || null,
    provider: passkeyProvider(k.aaguid, device),
    device,
    synced: k.backed_up == null ? null : !!Number(k.backed_up),
    created_at: k.created_at,
    last_used_at: k.last_used_at || null,
  };
}

/** One from auth.vesopa.com (vesopa_auth/src/routes/member_passkeys.js), the same shape. */
function vesopaPasskeyRow(k) {
  return {
    id: `vesopa:${k.id}`,
    kind: 'vesopa',
    name: k.name && k.name !== 'Passkey' ? k.name : null,
    provider: passkeyProvider(k.aaguid, k.device),
    device: k.device || null,
    synced: k.backup_state == null ? null : !!Number(k.backup_state),
    created_at: k.created_at,
    last_used_at: k.last_used_at || null,
  };
}

module.exports = function loyaltyAccountRoutes(deps) {
  const {
    pool, json, requireCustomer, customerToken, appBySlug, revokeSessions,
    callerIp, customerByEmail, ensureCard, joinScheme, brandFor, sendMail,
    cleanText, emailOk,
  } = deps;
  // Code and password checks per caller address (src/loyalty_guard.js).
  const verifyLimit = deps.verifyLimit || loyaltyGuard.verifyLimiter();

  /** Whether wrong passwords have locked this address or caller; a failed lookup is not a lock. */
  async function locked(office, email, ip) {
    try {
      return await loyaltyGuard.passwordLocked(pool, office, email, ip);
    } catch (e) {
      console.warn('[loyalty] could not read wrong-password counts:', e.message);
      return false;
    }
  }

  const router = express.Router();

  /** The venue, and what it allows, or an answer for the caller. */
  async function venue(req, res, method) {
    const app = await appBySlug(pool, req.params.slug);
    if (!app) {
      res.status(404).json({ error: 'There is no app at this address.' });
      return null;
    }
    const methods = await auth.methodsFor(pool, app.office);
    if (method && !methods[method]) {
      res.status(400).json({ error: 'That way of signing in is not switched on for this venue.' });
      return null;
    }
    return app;
  }

  /** Start a session for a membership, exactly as the code flow does. */
  async function signIn(req, office, customerId) {
    const sessionId = crypto.randomUUID();
    const platform = ['web', 'windows', 'android', 'ios'].includes(req.body && req.body.platform)
      ? req.body.platform : 'web';
    await pool.execute(
      `INSERT INTO epos_loyalty_app_sessions (id, office, customer_id, platform, user_agent, last_seen_at)
       VALUES (?, ?, ?, ?, ?, NOW())`,
      [sessionId, office, customerId, platform, cleanText(req.headers['user-agent'], 255)]
    );
    return customerToken(office, customerId, sessionId);
  }

  // ---- Signing in with a password ------------------------------------------

  /**
   * An email address and a password.
   *
   * A WRONG PASSWORD AND AN ADDRESS THAT IS NOT A MEMBER ANSWER THE SAME WAY.
   * Telling them apart would turn this into a way of asking the venue who its
   * customers are, which is the leak the code flow was already careful about.
   */
  router.post('/loyalty/v1/app/:slug/password', verifyLimit, json, async (req, res, next) => {
    try {
      const app = await venue(req, res, 'password');
      if (!app) return;
      const email = String((req.body || {}).email || '').trim().toLowerCase();
      const password = String((req.body || {}).password || '');
      if (!emailOk(email) || !password) {
        return res.status(400).json({ error: 'Enter your email address and password.' });
      }
      // Too many wrong passwords for this address, or from this caller: wait.
      // Counted whether or not the address is a member, and answered the same
      // way, so it tells a stranger nothing (bug hunt 2026-12-10, id 51).
      const ip = callerIp(req);
      if (await locked(app.office, email, ip)) {
        return res.status(429).json({ error: loyaltyGuard.TOO_MANY });
      }
      const [[customer]] = await pool.query(
        `SELECT id, password_hash FROM epos_customers
          WHERE email_key = ? AND LOWER(TRIM(email)) = ? ORDER BY created_at LIMIT 1`,
        [app.office, email]
      );
      // Always spends the bcrypt time, member or not.
      if (!(await auth.passwordMatches(customer, password))) {
        await loyaltyGuard.recordPasswordFailure(pool, app.office, email, ip)
          .catch((e) => console.warn('[loyalty] could not count a wrong password:', e.message));
        return res.status(401).json({ error: 'That email address and password do not match.' });
      }
      await loyaltyGuard.clearPasswordFailures(pool, app.office, email).catch(() => {});
      await ensureCard(pool, app.office, customer.id);
      res.json({ token: await signIn(req, app.office, customer.id) });
    } catch (e) {
      next(e);
    }
  });

  // ---- Signing in with a passkey -------------------------------------------

  /**
   * What the browser needs to offer a passkey.
   *
   * An email address is optional and is a hint, not a check: given one we can
   * name that member's credentials, and without one the browser offers whatever
   * discoverable passkey it holds. Either way this answers the same for an
   * address that is not a member — it simply names no credentials.
   */
  router.post('/loyalty/v1/app/:slug/passkey/options', json, async (req, res, next) => {
    try {
      const app = await venue(req, res, 'passkey');
      if (!app) return;
      const email = String((req.body || {}).email || '').trim().toLowerCase();
      const customer = email && emailOk(email)
        ? await customerByEmail(pool, app.office, email) : null;
      res.json(await auth.authenticationOptions(pool, { office: app.office, customer, env: passkeyEnv(req) }));
    } catch (e) {
      next(e);
    }
  });

  router.post('/loyalty/v1/app/:slug/passkey/verify', json, async (req, res, next) => {
    try {
      const app = await venue(req, res, 'passkey');
      if (!app) return;
      const result = await auth.verifyAuthentication(pool, { office: app.office, body: req.body || {}, env: passkeyEnv(req) });
      if (result.error) return res.status(401).json({ error: result.error });
      await ensureCard(pool, app.office, result.customerId);
      res.json({ token: await signIn(req, app.office, result.customerId) });
    } catch (e) {
      next(e);
    }
  });

  // ---- Signing in with a texted code ---------------------------------------

  /**
   * Text a code to a number the venue already holds for a member.
   *
   * ONLY TO A NUMBER THAT WAS PROVED, and only to one already on the books. A
   * texted code to any number typed in would let somebody claim the membership
   * that happens to carry it — and numbers get onto customer records by being
   * read out across a counter and typed by somebody in a hurry.
   *
   * Answers the same whether or not the number is known, for the same reason
   * the emailed code does.
   */
  /** True when a code was texted to this number at this venue in the last minute. */
  async function textedWithinMinute(office, phone) {
    const [[row]] = await pool.query(
      `SELECT COUNT(*) AS n FROM epos_loyalty_app_codes
        WHERE office = ? AND channel = 'sms' AND phone = ? AND created_at > NOW() - INTERVAL 1 MINUTE`,
      [office, phone]
    );
    return Number(row.n) > 0;
  }

  router.post('/loyalty/v1/app/:slug/sms', json, async (req, res, next) => {
    try {
      const app = await venue(req, res, 'code_sms');
      if (!app) return;
      const phone = cleanPhone(String((req.body || {}).phone || ''));
      if (!phone) return res.status(400).json({ error: 'Please enter your mobile number.' });

      const ip = callerIp(req);
      const [[recent]] = await pool.query(
        `SELECT COUNT(*) AS n FROM epos_loyalty_app_codes
          WHERE office = ? AND channel = 'sms' AND phone = ? AND created_at > NOW() - INTERVAL 1 HOUR`,
        [app.office, phone]
      );
      if (Number(recent.n) >= SMS_PER_HOUR) {
        return res.status(429).json({ error: 'Too many codes asked for. Please try again in an hour.' });
      }
      // One text per number per minute (owner, 2026-10-24). Answered exactly
      // as a sent one, so it cannot tell a stranger the number is a member's.
      if (await textedWithinMinute(app.office, phone)) return res.json({ ok: true, minutes: SMS_MINUTES });

      const [[customer]] = await pool.query(
        `SELECT id FROM epos_customers
          WHERE email_key = ? AND phone = ? AND phone_verified_at IS NOT NULL
          ORDER BY created_at LIMIT 1`,
        [app.office, phone]
      );
      if (customer) {
        const brand = await brandFor(pool, app.office, app);
        const reference = await postcoderSend(phone, brand.name);
        if (reference) {
          await pool.execute(
            `INSERT INTO epos_loyalty_app_codes
               (id, office, email, channel, phone, reference, code_hash, expires_at, ip_address)
             VALUES (?, ?, '', 'sms', ?, ?, '', NOW() + INTERVAL ${SMS_MINUTES} MINUTE, ?)`,
            [crypto.randomUUID(), app.office, phone, reference, ip]
          );
        }
      }
      res.json({ ok: true, minutes: SMS_MINUTES });
    } catch (e) {
      next(e);
    }
  });

  router.post('/loyalty/v1/app/:slug/sms/verify', verifyLimit, json, async (req, res, next) => {
    try {
      const app = await venue(req, res, 'code_sms');
      if (!app) return;
      const phone = cleanPhone(String((req.body || {}).phone || ''));
      const code = String((req.body || {}).code || '').trim();
      if (!phone || !/^\d{4,8}$/.test(code)) {
        return res.status(400).json({ error: 'Enter the code from the text message.' });
      }
      const [live] = await pool.query(
        `SELECT id, reference, attempts FROM epos_loyalty_app_codes
          WHERE office = ? AND channel = 'sms' AND phone = ?
            AND used_at IS NULL AND expires_at > NOW()
          ORDER BY created_at DESC LIMIT 3`,
        [app.office, phone]
      );
      // One try taken before Postcoder is asked, as for the emailed code.
      if (!(await loyaltyGuard.claimCodeTry(pool, live, SMS_TRIES))) {
        return res.status(400).json({ error: 'That code has expired. Ask for a new one.' });
      }
      let ok = false;
      for (const row of live) {
        // Postcoder generated and checks it; we never held the code itself.
        if (await postcoderVerify(row.reference, code)) { ok = true; break; }
      }
      if (!ok) return res.status(400).json({ error: 'That code is not right. Please try again.' });

      const [[customer]] = await pool.query(
        `SELECT id FROM epos_customers
          WHERE email_key = ? AND phone = ? AND phone_verified_at IS NOT NULL
          ORDER BY created_at LIMIT 1`,
        [app.office, phone]
      );
      if (!customer) return res.status(400).json({ error: 'That code is not right. Please try again.' });

      await pool.execute(
        `UPDATE epos_loyalty_app_codes SET used_at = NOW()
          WHERE office = ? AND channel = 'sms' AND phone = ? AND used_at IS NULL`,
        [app.office, phone]
      );
      await ensureCard(pool, app.office, customer.id);
      res.json({ token: await signIn(req, app.office, customer.id) });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Sign in with a mobile number Firebase proved (the phone apps, any
   * country). The number must already be proved on a membership at this venue,
   * exactly as with a texted code; it never creates one.
   */
  router.post('/loyalty/v1/app/:slug/phone/firebase', json, async (req, res, next) => {
    try {
      const app = await venue(req, res, 'code_sms');
      if (!app) return;
      let proved;
      try {
        proved = await firebasePhone.verifyPhoneToken((req.body || {}).id_token);
      } catch (e) {
        return res.status(400).json({ error: e.message });
      }
      const [[customer]] = await pool.query(
        `SELECT id FROM epos_customers
          WHERE email_key = ? AND phone = ? AND phone_verified_at IS NOT NULL
          ORDER BY created_at LIMIT 1`,
        [app.office, proved.phone]
      );
      if (!customer) {
        return res.status(404).json({
          error: 'That number is not on a membership here yet. Sign in another way, then add it under Account.',
        });
      }
      await ensureCard(pool, app.office, customer.id);
      res.json({ token: await signIn(req, app.office, customer.id) });
    } catch (e) {
      next(e);
    }
  });

  // ---- Continue with Vesopa -------------------------------------------------

  /**
   * Sign in with the Vesopa account the venue already issues.
   *
   * The app does the OAuth dance itself (it has a browser, or can open one) and
   * brings back the id token. This checks it and finds — or creates — the
   * membership behind it.
   *
   * MATCHED ON THE SUBJECT FIRST, THE EMAIL SECOND. An email at
   * auth.vesopa.com can be changed; the subject cannot. Matching on email alone
   * would hand somebody a membership by changing an address, and matching on
   * subject alone would strand every member who joined before this existed.
   */
  router.post('/loyalty/v1/app/:slug/vesopa', json, async (req, res, next) => {
    try {
      const app = await venue(req, res, 'vesopa');
      if (!app) return;
      /*
       * TWO WAYS IN, because the two kinds of app genuinely differ.
       *
       * The web app cannot swap a code for a token itself: that call wants
       * the client secret where there is one, and browsers would need auth
       * to allow cross-origin POSTs from every venue's address. So it sends
       * the code here and THIS server does the exchange. A token from auth
       * never touches the browser, which is the better arrangement anyway.
       *
       * A native app (Windows, and the phones later) opens a browser and
       * receives the answer on a loopback of its own, exactly as the till
       * and the display already do, and arrives here holding an id token.
       */
      const body = req.body || {};
      let idToken = String(body.id_token || '');
      if (!idToken && body.code) {
        idToken = await exchangeCode(String(body.code), String(body.code_verifier || ''),
          String(body.redirect_uri || ''));
        if (!idToken) return res.status(401).json({ error: 'That sign-in could not be completed.' });
      }
      const claims = await verifyVesopaToken(idToken);
      if (!claims) return res.status(401).json({ error: 'That sign-in could not be accepted.' });

      const email = String(claims.email || '').trim().toLowerCase();
      if (!claims.email_verified || !emailOk(email)) {
        return res.status(400).json({
          error: 'Your Vesopa account needs a confirmed email address before it can be used here.',
        });
      }

      let [[customer]] = await pool.query(
        'SELECT id FROM epos_customers WHERE email_key = ? AND vesopa_sub = ? ORDER BY created_at LIMIT 1',
        [app.office, String(claims.sub)]
      );
      if (!customer) customer = await customerByEmail(pool, app.office, email);
      if (!customer && await gate.membersOnly(pool, app.office)) {
        return res.status(403).json({ error: gate.NOT_LISTED, members_only: true });
      }
      if (!customer) {
        const id = await joinScheme(pool, app.office, {
          name: cleanText(claims.name, 120) || email.split('@')[0],
          email,
        });
        customer = { id };
      }
      await pool.execute(
        'UPDATE epos_customers SET vesopa_sub = ? WHERE id = ? AND email_key = ?',
        [String(claims.sub), customer.id, app.office]
      );
      await ensureCard(pool, app.office, customer.id);
      res.json({ token: await signIn(req, app.office, customer.id) });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Sign in with Apple, and with Google, from a venue's own app.
   *
   * The app signs in on the device and sends the provider's id token
   * (src/loyalty_social.js checks it). They come under the venue's "Continue
   * with Vesopa" switch: it is what the app's Apple and Google buttons are,
   * whichever way they reach the provider.
   *
   * MATCHED ON THE CONFIRMED EMAIL, as the code flow is. An Apple member who
   * chose "Hide my email" arrives with a relay address the club does not hold,
   * and in a members-only venue is told to ask the club, like any address
   * that is not on the books.
   */
  for (const provider of ['apple', 'google']) {
    router.post(`/loyalty/v1/app/:slug/${provider}`, json, async (req, res, next) => {
      try {
        const app = await venue(req, res, 'vesopa');
        if (!app) return;
        const body = req.body || {};
        const claims = await social.verify(provider, String(body.id_token || ''));
        if (!claims) return res.status(401).json({ error: 'That sign-in could not be accepted.' });
        const email = social.verifiedEmail(claims);
        if (!email || !emailOk(email)) {
          return res.status(400).json({ error: 'That account needs a confirmed email address to be used here.' });
        }
        let customer = await customerByEmail(pool, app.office, email);
        if (!customer && await gate.membersOnly(pool, app.office)) {
          return res.status(403).json({ error: gate.NOT_LISTED, members_only: true });
        }
        if (!customer) {
          const id = await joinScheme(pool, app.office, {
            name: cleanText(body.name || claims.name, 120) || email.split('@')[0],
            email,
          });
          customer = { id };
        }
        await ensureCard(pool, app.office, customer.id);
        res.json({ token: await signIn(req, app.office, customer.id) });
      } catch (e) {
        next(e);
      }
    });
  }

  /**
   * Continue with Vesopa from the Store app, which has no venue yet.
   *
   * The app signs in with Vesopa first and this says where that account may
   * go: one venue, and the member is signed straight in; several, and it lists
   * them for the member to choose, then is called again with `slug`; none, and
   * it says to ask the venue for an invitation. It never makes a membership --
   * see auth.venuesForVesopa.
   *
   * A native app only: it arrives holding an id token it exchanged itself. The
   * web app is always at one venue's address and uses /app/:slug/vesopa.
   */
  router.post('/loyalty/v1/vesopa', json, async (req, res, next) => {
    try {
      const body = req.body || {};
      const claims = await verifyVesopaToken(String(body.id_token || ''));
      if (!claims) return res.status(401).json({ error: 'That sign-in could not be accepted.' });

      const email = String(claims.email || '').trim().toLowerCase();
      if (!claims.email_verified || !emailOk(email)) {
        return res.status(400).json({
          error: 'Your Vesopa account needs a confirmed email address before it can be used here.',
        });
      }

      const venues = await auth.venuesForVesopa(pool, { sub: String(claims.sub || ''), email });
      if (!venues.length) {
        return res.status(403).json({
          error: `No venue has given ${email} access yet. Ask your venue to invite this email address.`,
          email,
        });
      }

      const wanted = body.slug ? String(body.slug).toLowerCase() : null;
      const chosen = wanted ? venues.find((v) => v.slug === wanted) : (venues.length === 1 ? venues[0] : null);
      if (wanted && !chosen) {
        return res.status(403).json({ error: 'This Vesopa account has not been given access to that venue.' });
      }
      if (!chosen) {
        return res.json({ venues: venues.map((v) => ({ slug: v.slug, name: v.name, icon: v.icon })) });
      }

      await pool.execute(
        'UPDATE epos_customers SET vesopa_sub = ? WHERE id = ? AND email_key = ?',
        [String(claims.sub), chosen.customerId, chosen.office]
      );
      await ensureCard(pool, chosen.office, chosen.customerId);
      res.json({
        token: await signIn(req, chosen.office, chosen.customerId),
        venue: { slug: chosen.slug, name: chosen.name },
      });
    } catch (e) {
      next(e);
    }
  });

  /*
   * Continue with Vesopa's server half -- the code swap and the id token check
   * -- lives in src/vesopa_idtoken.js, shared with the loyalty website's
   * administrator sign-in.
   */
  const exchangeCode = (code, verifier, redirectUri) => idtoken.exchangeCode({
    code, verifier, redirectUri: redirectUri || `https://${callbackHost()}/app/vesopa/callback`,
  });
  const verifyVesopaToken = (idToken) => idtoken.verify(idToken);

  // ---- The member's own account --------------------------------------------

  /** Who they are and what they can prove, for the account page. */
  router.get('/loyalty/v1/me/account', requireCustomer, async (req, res, next) => {
    try {
      const [[c]] = await pool.query(
        `SELECT name, email, phone, phone_verified_at, password_set_at, vesopa_sub
           FROM epos_customers WHERE id = ? AND email_key = ?`,
        [req.customerId, req.office]
      );
      if (!c) return res.status(404).json({ error: 'Your membership could not be found.' });
      // SELECT *: aaguid, device and backed_up arrive with
      // schema_loyalty_passkey_devices.sql, and a server without them yet
      // still lists the passkeys (passkeyRow reads what is there).
      const [keys] = await pool.query(
        `SELECT * FROM epos_loyalty_passkeys
          WHERE office = ? AND customer_id = ? AND revoked_at IS NULL ORDER BY created_at`,
        [req.office, req.customerId]
      );
      const vesopaKeys = c.vesopa_sub ? await vesopaPasskeys.listVesopaPasskeys(c.vesopa_sub) : null;
      const [devices] = await pool.query(
        `SELECT id, platform, user_agent, created_at, last_seen_at FROM epos_loyalty_app_sessions
          WHERE office = ? AND customer_id = ? AND revoked_at IS NULL ORDER BY last_seen_at DESC`,
        [req.office, req.customerId]
      );
      const [[settings]] = await pool.query(
        'SELECT auth_policy, self_service FROM epos_loyalty_app WHERE office = ?', [req.office]
      );
      const config = await auth.configFor(pool, req.office, settings);
      res.json({
        name: c.name,
        email: c.email,
        phone: c.phone || null,
        phone_verified: !!c.phone_verified_at,
        has_password: !!c.password_set_at,
        vesopa_linked: !!c.vesopa_sub,
        passkeys: [
          ...keys.map(passkeyRow),
          ...(vesopaKeys || []).map(vesopaPasskeyRow),
        ],
        devices: devices.map(({ user_agent: ua, ...d }) => ({
          ...d, label: deviceLabel(d.platform, ua), current: d.id === req.sessionId,
        })),
        can_edit: config.self_service,
        methods: config.methods,
      });
    } catch (e) {
      next(e);
    }
  });

  /** Change the name on the card. */
  router.put('/loyalty/v1/me/account', requireCustomer, json, async (req, res, next) => {
    try {
      const [[settings]] = await pool.query(
        'SELECT auth_policy, self_service FROM epos_loyalty_app WHERE office = ?', [req.office]
      );
      const config = await auth.configFor(pool, req.office, settings);
      if (!config.self_service) {
        return res.status(403).json({ error: 'This venue keeps member details itself. Please ask at the venue.' });
      }
      const name = cleanText((req.body || {}).name, 120);
      if (!name) return res.status(400).json({ error: 'Please give a name for the card.' });
      await pool.execute(
        'UPDATE epos_customers SET name = ? WHERE id = ? AND email_key = ?',
        [name, req.customerId, req.office]
      );
      res.json({ ok: true, name });
    } catch (e) {
      next(e);
    }
  });

  /**
   * Set, change or remove a password.
   *
   * Changing one needs the old password; setting a first one does not, because
   * the member proved themselves getting into the app and has nothing older to
   * prove. Removing one needs it, so a borrowed unlocked phone cannot quietly
   * take a password off an account.
   */
  router.post('/loyalty/v1/me/password', requireCustomer, json, async (req, res, next) => {
    try {
      const methods = await auth.methodsFor(pool, req.office);
      if (!methods.password) {
        return res.status(400).json({ error: 'This venue does not use passwords.' });
      }
      const [[c]] = await pool.query(
        'SELECT password_hash, password_set_at FROM epos_customers WHERE id = ? AND email_key = ?',
        [req.customerId, req.office]
      );
      if (!c) return res.status(404).json({ error: 'Your membership could not be found.' });

      const body = req.body || {};
      const remove = body.remove === true;
      if ((c.password_set_at || remove) && !(await auth.passwordMatches(c, body.current))) {
        return res.status(401).json({ error: 'That is not your current password.' });
      }
      if (remove) {
        await pool.execute(
          'UPDATE epos_customers SET password_hash = NULL, password_set_at = NULL WHERE id = ? AND email_key = ?',
          [req.customerId, req.office]
        );
        return res.json({ ok: true, has_password: false });
      }
      const problem = auth.passwordProblem(body.password);
      if (problem) return res.status(400).json({ error: problem });
      await pool.execute(
        'UPDATE epos_customers SET password_hash = ?, password_set_at = NOW() WHERE id = ? AND email_key = ?',
        [await auth.hashPassword(body.password), req.customerId, req.office]
      );
      res.json({ ok: true, has_password: true });
    } catch (e) {
      next(e);
    }
  });

  /** Add a phone number: a code is texted to it, and it counts for nothing until proved. */
  router.post('/loyalty/v1/me/phone', requireCustomer, json, async (req, res, next) => {
    try {
      if (!process.env.POSTCODER_API_KEY) {
        return res.status(400).json({ error: 'Phone numbers cannot be confirmed on this server yet.' });
      }
      const phone = cleanPhone(String((req.body || {}).phone || ''));
      if (!phone) return res.status(400).json({ error: 'Please enter a mobile number.' });
      // One text per number per minute, and the same hourly cap as sign-in.
      if (await textedWithinMinute(req.office, phone)) {
        return res.status(429).json({ error: 'A code was sent less than a minute ago. Please wait a moment, then ask for a new one.' });
      }
      const [[hour]] = await pool.query(
        `SELECT COUNT(*) AS n FROM epos_loyalty_app_codes
          WHERE office = ? AND channel = 'sms' AND phone = ? AND created_at > NOW() - INTERVAL 1 HOUR`,
        [req.office, phone]
      );
      if (Number(hour.n) >= SMS_PER_HOUR) {
        return res.status(429).json({ error: 'Too many codes asked for. Please try again in an hour.' });
      }
      const [[settings]] = await pool.query('SELECT app_name FROM epos_loyalty_app WHERE office = ?', [req.office]);
      const brand = await brandFor(pool, req.office, settings);
      const reference = await postcoderSend(phone, brand.name);
      if (!reference) return res.status(502).json({ error: 'That text could not be sent. Please try again shortly.' });
      await pool.execute(
        `INSERT INTO epos_loyalty_app_codes
           (id, office, email, channel, phone, reference, code_hash, expires_at, ip_address)
         VALUES (?, ?, '', 'sms', ?, ?, '', NOW() + INTERVAL ${SMS_MINUTES} MINUTE, ?)`,
        [crypto.randomUUID(), req.office, phone, reference, callerIp(req)]
      );
      res.json({ ok: true, minutes: SMS_MINUTES });
    } catch (e) {
      next(e);
    }
  });

  router.post('/loyalty/v1/me/phone/verify', verifyLimit, requireCustomer, json, async (req, res, next) => {
    try {
      const phone = cleanPhone(String((req.body || {}).phone || ''));
      const code = String((req.body || {}).code || '').trim();
      if (!phone || !code) return res.status(400).json({ error: 'Enter the code from the text message.' });
      const [live] = await pool.query(
        `SELECT id, reference, attempts FROM epos_loyalty_app_codes
          WHERE office = ? AND channel = 'sms' AND phone = ?
            AND used_at IS NULL AND expires_at > NOW()
          ORDER BY created_at DESC LIMIT 3`,
        [req.office, phone]
      );
      if (!(await loyaltyGuard.claimCodeTry(pool, live, SMS_TRIES))) {
        return res.status(400).json({ error: 'That code has expired. Ask for a new one.' });
      }
      let ok = false;
      for (const row of live) {
        if (await postcoderVerify(row.reference, code)) { ok = true; break; }
      }
      if (!ok) return res.status(400).json({ error: 'That code is not right. Please try again.' });
      /*
       * ONE PROVED NUMBER PER MEMBERSHIP, per venue. Two memberships sharing a
       * proved number would make a texted code ambiguous, and the sign-in would
       * pick whichever row came back first.
       */
      await pool.execute(
        `UPDATE epos_customers SET phone_verified_at = NULL
          WHERE email_key = ? AND phone = ? AND id <> ?`,
        [req.office, phone, req.customerId]
      );
      await pool.execute(
        'UPDATE epos_customers SET phone = ?, phone_verified_at = NOW() WHERE id = ? AND email_key = ?',
        [phone, req.customerId, req.office]
      );
      await pool.execute(
        `UPDATE epos_loyalty_app_codes SET used_at = NOW()
          WHERE office = ? AND channel = 'sms' AND phone = ? AND used_at IS NULL`,
        [req.office, phone]
      );
      res.json({ ok: true, phone });
    } catch (e) {
      next(e);
    }
  });

  /** Add a mobile number Firebase proved: it counts at once, as a confirmed number. */
  router.post('/loyalty/v1/me/phone/firebase', requireCustomer, json, async (req, res, next) => {
    try {
      let proved;
      try {
        proved = await firebasePhone.verifyPhoneToken((req.body || {}).id_token);
      } catch (e) {
        return res.status(400).json({ error: e.message });
      }
      // One proved number per membership, per venue (see /me/phone/verify).
      await pool.execute(
        `UPDATE epos_customers SET phone_verified_at = NULL
          WHERE email_key = ? AND phone = ? AND id <> ?`,
        [req.office, proved.phone, req.customerId]
      );
      await pool.execute(
        'UPDATE epos_customers SET phone = ?, phone_verified_at = NOW() WHERE id = ? AND email_key = ?',
        [proved.phone, req.customerId, req.office]
      );
      res.json({ ok: true, phone: proved.phone });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/loyalty/v1/me/phone', requireCustomer, async (req, res, next) => {
    try {
      await pool.execute(
        'UPDATE epos_customers SET phone_verified_at = NULL WHERE id = ? AND email_key = ?',
        [req.customerId, req.office]
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  // ---- The member's passkeys ------------------------------------------------

  router.post('/loyalty/v1/me/passkeys/options', requireCustomer, json, async (req, res, next) => {
    try {
      const methods = await auth.methodsFor(pool, req.office);
      if (!methods.passkey) return res.status(400).json({ error: 'This venue does not use passkeys.' });
      const [[c]] = await pool.query(
        'SELECT id, name, email, member_no FROM epos_customers WHERE id = ? AND email_key = ?',
        [req.customerId, req.office]
      );
      if (!c) return res.status(404).json({ error: 'Your membership could not be found.' });
      // The club's name goes with the email, so the phone's passkey sheet and
      // its password list say whose passkey it is (owner, 2026-10-25).
      const [[settings]] = await pool.query('SELECT app_name FROM epos_loyalty_app WHERE office = ?', [req.office]);
      const brand = await brandFor(pool, req.office, settings);
      res.json(await auth.registrationOptions(pool, { office: req.office, customer: c, env: passkeyEnv(req), venueName: brand && brand.name }));
    } catch (e) {
      next(e);
    }
  });

  router.post('/loyalty/v1/me/passkeys', requireCustomer, json, async (req, res, next) => {
    try {
      const methods = await auth.methodsFor(pool, req.office);
      if (!methods.passkey) return res.status(400).json({ error: 'This venue does not use passkeys.' });
      const [[c]] = await pool.query(
        'SELECT id FROM epos_customers WHERE id = ? AND email_key = ?', [req.customerId, req.office]
      );
      if (!c) return res.status(404).json({ error: 'Your membership could not be found.' });
      // Where it was added, in the words the devices list uses: this
      // session's platform and the User-Agent of the request making it.
      const [[session]] = await pool.query(
        'SELECT platform FROM epos_loyalty_app_sessions WHERE id = ?', [req.sessionId]
      );
      const device = deviceLabel(session ? session.platform : 'web', req.headers['user-agent']);
      const result = await auth.saveRegistration(pool, {
        office: req.office, customer: c, body: req.body || {}, name: (req.body || {}).name, device, env: passkeyEnv(req),
      });
      if (result.error) return res.status(400).json({ error: result.error });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.delete('/loyalty/v1/me/passkeys/:id', requireCustomer, async (req, res, next) => {
    try {
      const id = String(req.params.id);
      // One on the member's Vesopa account: auth removes it (see
      // src/vesopa_member_passkeys.js), for the account linked to THIS
      // membership and no other.
      if (id.startsWith('vesopa:')) {
        const [[c]] = await pool.query(
          'SELECT vesopa_sub FROM epos_customers WHERE id = ? AND email_key = ?', [req.customerId, req.office]
        );
        if (!c || !c.vesopa_sub) return res.status(404).json({ error: 'That passkey could not be found.' });
        const result = await vesopaPasskeys.removeVesopaPasskey(c.vesopa_sub, id.slice('vesopa:'.length));
        if (result.error) return res.status(409).json({ error: result.error });
        return res.json({ ok: true });
      }
      await pool.execute(
        `UPDATE epos_loyalty_passkeys SET revoked_at = NOW()
          WHERE id = ? AND office = ? AND customer_id = ? AND revoked_at IS NULL`,
        [String(req.params.id), req.office, req.customerId]
      );
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  /** Sign every other device out, leaving this one signed in. */
  /** Sign out one device, from the list under Account. Never the one asking. */
  router.delete('/loyalty/v1/me/devices/:id', requireCustomer, async (req, res, next) => {
    try {
      const id = String(req.params.id || '');
      if (id === req.sessionId) {
        return res.status(400).json({ error: 'That is this device. Use Sign out instead.' });
      }
      const n = await revokeSessions(
        'office = ? AND customer_id = ? AND id = ?',
        [req.office, req.customerId, id]
      );
      if (!n) return res.status(404).json({ error: 'That device is already signed out.' });
      res.json({ ok: true });
    } catch (e) {
      next(e);
    }
  });

  router.post('/loyalty/v1/me/signout-others', requireCustomer, async (req, res, next) => {
    try {
      const n = await revokeSessions(
        'office = ? AND customer_id = ? AND id <> ?',
        [req.office, req.customerId, req.sessionId]
      );
      res.json({ ok: true, signed_out: n });
    } catch (e) {
      next(e);
    }
  });

  return router;
};
module.exports.deviceLabel = deviceLabel;
module.exports.passkeyRow = passkeyRow;
module.exports.vesopaPasskeyRow = vesopaPasskeyRow;
