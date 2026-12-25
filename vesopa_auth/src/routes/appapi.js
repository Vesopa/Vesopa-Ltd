/**
 * The small API an application uses to decide who may use IT.
 *
 * WHY IT EXISTS. The owner's rule, in his words: *"anyone can register account
 * to Vesopa Account but not every Oauth apps let's anyone to connect to their
 * app, admin decide that. Ex: Vespa Kitchen menu anyone can accept and use the
 * app. Vesopa Backoffice whereas Backoffice admin decides and create user and
 * invite that user through Vesopa account."*
 *
 * The developer portal can do this by hand, and that is right for somebody who
 * builds on Vesopa. It is wrong for a back-office manager adding a new member
 * of staff on a Tuesday: they are already on a screen where they create the
 * staff member, they have never heard of a developer portal, and telling them
 * to go and find one is how a feature becomes unused. So the application does
 * it on their behalf, from its own screen, with its own credentials.
 *
 * WHAT AN APPLICATION MAY DO HERE, and it is deliberately three verbs:
 *
 *   invite an address to ITSELF
 *   see the invitations it has issued and not yet had accepted
 *   withdraw one
 *
 * WHAT IT MAY NOT DO. It cannot read the identity provider's users, cannot ask
 * whether an address has a Vesopa account, and cannot grant itself anything for
 * anybody else. Every one of those is a way to turn a customer's back office
 * into a tool for enumerating everybody who has ever held a Vesopa account, and
 * an application only ever sees the people who have a membership row for it.
 *
 * THE INVITATION IS STILL NOT A WAY IN. It grants a membership to whoever
 * proves they own the address, and the proving is the ordinary sign-in. An
 * application with stolen credentials can post invitations to addresses; it
 * cannot make anybody accept one, and it cannot read anything back about a
 * person who has not.
 */

const express = require('express');

const db = require('../db');
const clients = require('../oauth/clients');
const invitations = require('../invitations');
const events = require('../events');
const rateLimit = require('../ratelimit');
const { normaliseEmail } = require('../normalise');
const venueAccess = require('../venue_access');
const connections = require('../connections');

const router = express.Router();

function problem(res, status, error, description) {
  return res.status(status).json({ error, error_description: description });
}

/**
 * The application, authenticated by its own client credentials.
 *
 * CONFIDENTIAL CLIENTS ONLY. A public client's "credentials" are in a phone
 * app or a page's source, so anybody at all would be able to send invitations
 * in a venue's name — and an invitation is an email that arrives with somebody
 * else's branding on it. The till and the kitchen screen are public clients and
 * are refused here; the back office is confidential and is the one that needs
 * this.
 */
async function authenticate(req) {
  let { client_id: clientId, client_secret: secret } = req.body || {};

  const header = String(req.get('authorization') || '');
  if (header.startsWith('Basic ')) {
    const decoded = Buffer.from(header.slice(6), 'base64').toString('utf8');
    const at = decoded.indexOf(':');
    if (at > 0) {
      clientId = decodeURIComponent(decoded.slice(0, at));
      secret = decodeURIComponent(decoded.slice(at + 1));
    }
  }

  const application = await clients.find(clientId);
  if (!application) return { error: 'invalid_client' };
  if (clients.isPublic(application)) {
    return { error: 'invalid_client', description: 'This endpoint needs a confidential client.' };
  }
  if (!(await clients.verifySecret(application, secret))) {
    return { error: 'invalid_client', description: 'Client authentication failed.' };
  }
  return { application };
}

/** Every route here authenticates the same way and is limited the same way. */
async function gate(req, res) {
  const auth = await authenticate(req);
  if (auth.error) {
    problem(res, 401, auth.error, auth.description || 'Client authentication failed.');
    return null;
  }

  /*
   * Limited on the CLIENT, because that is what is being spent: each of these
   * can send an email, and a loop in somebody's integration should cost them a
   * 429 rather than cost us a mail reputation.
   */
  const attempt = await rateLimit.hit('app-invite', String(auth.application.id), {
    limit: 60,
    windowSeconds: 3600,
  });
  if (!attempt.allowed) {
    problem(res, 429, 'rate_limited', 'Too many invitations from this application this hour.');
    return null;
  }
  return auth.application;
}

// ---------------------------------------------------------------------------
// Invite somebody to this application
// ---------------------------------------------------------------------------

router.post('/api/app/invitations', async (req, res, next) => {
  try {
    const application = await gate(req, res);
    if (!application) return undefined;

    const email = String(req.body.email || '').trim();
    if (!normaliseEmail(email)) {
      return problem(res, 400, 'invalid_request', 'A valid email address is required.');
    }
    if ((await require('../mail_domain').canReceiveMail(normaliseEmail(email))) === false) {
      return problem(res, 400, 'invalid_request', require('../mail_domain').noMailMessage(email));
    }

    /*
     * A role, if one was named — BY KEY, and only one of this application's
     * own. Applications know their roles by the key they chose ("manager"),
     * not by a numeric id in our database, and accepting an id would let one
     * application grant another's role.
     */
    let roleId = null;
    if (req.body.role) {
      const role = await db.one(
        'SELECT id FROM application_roles WHERE application_id = ? AND role_key = ?',
        [application.id, String(req.body.role).slice(0, 64)],
      );
      if (!role) {
        return problem(res, 400, 'invalid_request', 'That role is not one this application defines.');
      }
      roleId = role.id;
    }

    const result = await invitations.create({
      email,
      // No person invited them — the application did, on somebody's behalf. The
      // audit line records the application, which is the honest answer.
      invitedBy: null,
      applicationId: application.id,
      roleId,
      message: String(req.body.message || '').slice(0, 500),
      ip: req.clientIp,
    });

    if (!result.ok) return problem(res, 409, 'conflict', result.error);

    await events.recordAudit({
      actorType: 'application',
      action: 'invitation.created',
      targetType: 'invitation',
      targetId: result.publicId,
      applicationId: application.id,
      detail: { email: normaliseEmail(email), role: req.body.role || null },
      ip: req.clientIp,
    });

    /*
     * The URL comes back as well as being emailed. Somebody whose email is
     * exactly the thing that is broken is one of the commonest reasons for an
     * invitation, and the back office can then show it to the manager to read
     * out. It is a bearer credential for seven days, so it is returned to the
     * application that asked and never logged.
     */
    return res.status(201).json({
      id: result.publicId,
      email,
      url: result.url,
      expires_in_days: invitations.TTL_DAYS,
    });
  } catch (error) {
    return next(error);
  }
});

// ---------------------------------------------------------------------------
// What is outstanding
// ---------------------------------------------------------------------------

router.post('/api/app/invitations/list', async (req, res, next) => {
  try {
    const application = await gate(req, res);
    if (!application) return undefined;

    const waiting = await invitations.list({ applicationId: application.id });
    return res.json({
      invitations: waiting.map((row) => ({
        id: row.public_id,
        email: row.email,
        role: row.role_name || null,
        created_at: row.created_at,
        expires_at: row.expires_at,
        sent_count: row.sent_count,
      })),
    });
  } catch (error) {
    return next(error);
  }
});

router.post('/api/app/invitations/:id/revoke', async (req, res, next) => {
  try {
    const application = await gate(req, res);
    if (!application) return undefined;

    // Scoped to this application, so an id from somewhere else is a 404 and not
    // a way to withdraw a stranger's invitation.
    const invitation = await invitations.forApplication(req.params.id, application.id);
    if (!invitation) return problem(res, 404, 'not_found', 'No such invitation.');

    await invitations.revoke(invitation.public_id, null, req.clientIp);
    return res.json({ id: invitation.public_id, revoked: true });
  } catch (error) {
    return next(error);
  }
});


/*
 * ---------------------------------------------------------------------------
 * What a customer has paid for
 * ---------------------------------------------------------------------------
 *
 * WHY THIS IS HERE AND NOT IN THE BACK OFFICE.
 *
 * The back office grew its own copy of this: a table of how many tills, kitchen
 * screens, displays and kiosks a venue may run. Meanwhile auth already held the
 * subscriptions -- with a quantity, a status, and a renewal date -- because
 * this is where a customer buys and manages them. Two places holding one number
 * is two places to change it and one of them will be wrong, and the wrong one
 * is what refuses a kitchen screen during service.
 *
 * So: auth answers what is OWED. The back office decides what to DO about it --
 * counting seats, binding keys, refusing the sixth till. Different jobs, one
 * number, and the number lives where it is sold.
 *
 * STATUS IS RETURNED, NOT RESOLVED. `expired` does not mean the same thing for
 * a kiosk as for a display, and the grace a venue gets is a commercial decision
 * the back office makes. Deciding it here would bake one answer into every
 * product at once.
 *
 * FIRST-PARTY ONLY. A venue's subscriptions are its commercial relationship
 * with Vesopa and are nobody else's business -- so this is not part of the
 * public application API, even for an application that venue uses.
 */
router.post('/api/app/entitlements', async (req, res, next) => {
  try {
    /*
     * Authenticated like the invitation routes but NOT through `gate`, which
     * spends the invitation rate limit. Reading what a venue pays for costs
     * nothing and happens on a schedule across every venue; sharing a budget
     * meant for sending email would have a licence refresh quietly use up a
     * venue's ability to invite staff.
     */
    const auth = await authenticate(req);
    if (auth.error) {
      return problem(res, 401, auth.error, auth.description || 'Client authentication failed.');
    }
    const application = auth.application;

    const attempt = await rateLimit.hit('app-entitlements', String(application.id), {
      limit: 600,
      windowSeconds: 3600,
    });
    if (!attempt.allowed) {
      return problem(res, 429, 'rate_limited', 'Too many entitlement lookups this hour.');
    }

    if (!Number(application.is_first_party)) {
      return problem(
        res,
        403,
        'forbidden',
        'What a customer pays Vesopa is not available to third-party applications.',
      );
    }

    const organisationId = Number(req.body.organisation_id);
    if (!Number.isInteger(organisationId) || organisationId <= 0) {
      return problem(res, 400, 'invalid_request', 'Which organisation?');
    }

    const organisation = await db.one(
      'SELECT id, name, slug FROM organisations WHERE id = ?',
      [organisationId],
    );
    if (!organisation) {
      return problem(res, 404, 'not_found', 'No such organisation.');
    }

    const rows = await db.query(
      `SELECT p.slug, p.name, s.plan_label, s.quantity, s.status,
              s.renews_at, s.ends_at
         FROM subscriptions s
         JOIN products p ON p.id = s.product_id
        WHERE s.organisation_id = ?
        ORDER BY p.sort`,
      [organisationId],
    );

    const products = {};
    for (const row of rows) {
      /*
       * The HIGHEST quantity wins where a product has been bought twice --
       * an upgrade often arrives as a second row rather than an edit, and
       * summing would double a venue's allowance the day they change plan.
       * An active row always beats an inactive one.
       */
      const held = products[row.slug];
      const better =
        !held ||
        (row.status === 'active' && held.status !== 'active') ||
        (row.status === held.status && Number(row.quantity) > held.quantity);
      if (!better) continue;
      products[row.slug] = {
        product: row.name,
        plan: row.plan_label,
        quantity: Number(row.quantity) || 0,
        status: row.status,
        renews_at: row.renews_at,
        ends_at: row.ends_at,
      };
    }

    return res.json({
      organisation: { id: organisation.id, name: organisation.name, slug: organisation.slug },
      products,
      as_at: new Date().toISOString(),
    });
  } catch (error) {
    return next(error);
  }
});

// ---------------------------------------------------------------------------
// Venue access, from admin.vesopa.com (and grant only, from the back office; src/venue_access.js)
// ---------------------------------------------------------------------------

/**
 * POST /api/app/venue-access
 *   { action: 'status', emails: [..up to 50] }  -> { people: [...] }
 *   { action: 'grant' | 'remove', email, actor } -> { person }
 *
 * Only the applications in ACCESS_MANAGERS, by slug, and only confidential
 * first-party ones (authenticate() already refuses public clients). Its own
 * rate limit, so it never spends a venue's invitation budget.
 */
/**
 * Limited by address BEFORE the client secret is checked, so this door cannot
 * be used to guess a secret: 600 tries an hour from one address (admin.vesopa.com's
 * own calls, page loads and the 10-minute sync, stay well inside it). (The per
 * client budget below is checked after.)
 */
const byAddress = (bucket) => async (req, res, next) => {
  try {
    const attempt = await rateLimit.hit(bucket, String(req.clientIp || req.ip || ''), {
      limit: 600,
      windowSeconds: 3600,
    });
    if (!attempt.allowed) return problem(res, 429, 'rate_limited', 'Too many attempts from this address.');
    return next();
  } catch (error) {
    return next(error);
  }
};

const venueAccessByAddress = byAddress('app-venue-access-ip');
router.post('/api/app/venue-access', venueAccessByAddress, async (req, res, next) => {
  try {
    const auth = await authenticate(req);
    if (auth.error) return problem(res, 401, auth.error, auth.description || 'Client authentication failed.');
    const application = auth.application;
    if (!venueAccess.ACCESS_MANAGERS.has(application.slug) || !Number(application.is_first_party)) {
      return problem(res, 403, 'forbidden', 'This application may not manage venue access.');
    }
    const attempt = await rateLimit.hit('app-venue-access', String(application.id), { limit: 1200, windowSeconds: 3600 });
    if (!attempt.allowed) return problem(res, 429, 'rate_limited', 'Too many venue access calls this hour.');

    const action = String(req.body.action || '');
    if (action === 'status') {
      const emails = (Array.isArray(req.body.emails) ? req.body.emails : []).slice(0, 50).map((e) => String(e || '').trim());
      const people = [];
      // eslint-disable-next-line no-await-in-loop -- a venue has a few people
      for (const e of emails) people.push(await venueAccess.status(e));
      return res.json({ people });
    }
    if (action === 'remove' && venueAccess.GRANT_ONLY.has(application.slug)) {
      return problem(res, 403, 'forbidden', 'This application may grant venue access, not take it away.');
    }
    if (action === 'grant' || action === 'remove') {
      const opts = { actor: req.body.actor || '', applicationId: application.id, ip: req.clientIp };
      const person = await venueAccess[action](String(req.body.email || '').trim(), opts);
      return res.json({ person });
    }
    return problem(res, 400, 'invalid_request', 'action must be status, grant or remove.');
  } catch (error) {
    if (error.status === 400) return problem(res, 400, 'invalid_request', error.message);
    return next(error);
  }
});

// ---------------------------------------------------------------------------
// Services a venue has connected, such as Xero, from the back office
// (src/connections.js)
// ---------------------------------------------------------------------------

/**
 * POST /api/app/venue-connections
 *   { connections: [{ service, venue_email, venue_name, account_name,
 *                     state: 'connected' | 'reconnect' | 'none',
 *                     manage_url, people: [addresses who may see it] }] }
 *   -> { saved, removed }
 *
 * Told, never asked: nothing about a person, or whether an address has an
 * account, comes back. Let in and limited as venue-access is.
 */
router.post('/api/app/venue-connections', byAddress('app-venue-connections-ip'), async (req, res, next) => {
  try {
    const auth = await authenticate(req);
    if (auth.error) return problem(res, 401, auth.error, auth.description || 'Client authentication failed.');
    const application = auth.application;
    if (!connections.SENDERS.has(application.slug) || !Number(application.is_first_party)) {
      return problem(res, 403, 'forbidden', 'This application may not list what venues have connected.');
    }
    const attempt = await rateLimit.hit('app-venue-connections', String(application.id), { limit: 1200, windowSeconds: 3600 });
    if (!attempt.allowed) return problem(res, 429, 'rate_limited', 'Too many venue connection calls this hour.');

    const { saved, removed, changed } = await connections.save(application, (req.body || {}).connections);
    for (const change of changed) {
      // eslint-disable-next-line no-await-in-loop -- one venue at a time
      await events.recordAudit({
        actorType: 'application',
        action: 'venue_connection.changed',
        targetType: 'venue',
        targetId: change.venue.slice(0, 64),
        applicationId: application.id,
        detail: change,
        ip: req.clientIp,
      });
    }
    return res.json({ saved, removed });
  } catch (error) {
    if (error instanceof connections.InvalidConnection) return problem(res, 400, 'invalid_request', error.message);
    return next(error);
  }
});

module.exports = router;
