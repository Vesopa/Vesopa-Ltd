# vesopa_web: vesopaepos.com

The public Vesopa EPOS website. Shop owners and prospects use it to read about
Vesopa EPOS, see prices, start a 14-day free trial, buy hardware (tills,
kitchen screen, printers, scanner, kiosk), download the apps, and send demo,
support, training and job enquiries. Vesopa staff use its `/admin` panel to
handle those enquiries, approve back-office logins, track offices (customers)
and their payments, edit the pricing packages, write the blog and manage files.
It is Node + Express 5 + EJS, with no build step, and replaced the old PHP site
(once in `/Applications/MAMP/htdocs/vesopaepos`).

- Live at **https://vesopaepos.com** (`www.` 301s to it), port **5065** behind nginx.
- Live box: the Hestia server shared with the back office and auth.vesopa.com,
  Hestia user `vesopasoftware`, app folder
  `/home/vesopasoftware/web/vesopaepos.com/private/nodeapp`, pm2 name
  **`vesopaepos.com`** (it moved there from the old AWS box with
  [`tool/migrate_old_box.py`](../tool/migrate_old_box.py)).
- Version: `package.json` says **1.0.0**; the site is not versioned beyond
  that. Last code change: 2026-11-30 (hardware features), deployed 2026-12-01.

## How it fits with the other Vesopa apps

- **Database:** shares MySQL/MariaDB `vesopa_eposdb` with the back office
  ([`vesopa_server`](../vesopa_server), backoffice.vesopaepos.com, port 5060).
  Approving a demo request in `/admin` writes the `backoffice_users` row the
  back office then signs in with. This site owns only its own tables (see
  `schema*.sql`); the till and back-office tables belong to `vesopa_server` and
  must never be moved by this site's scripts.
- **auth.vesopa.com** ([`vesopa_auth`](../vesopa_auth)): OpenID Connect sign-in.
  "Connect with Vesopa" is the only way into `/admin` (since 2026-09-22), and
  customers can use "Continue with Vesopa" on `/account`. Each venue is also an
  organisation on auth.vesopa.com (`src/vesopa-venues.js`,
  `scripts/provision-venue-orgs.js`).
- **admin.vesopa.com** ([`vesopa_admin`](../vesopa_admin)): its Subscriptions
  page reads and acts on this site's subscriptions through `/api/subs*`
  (Bearer `SUBS_SERVICE_KEY`; see `vesopa_admin/src/apps/web.js`).
- **Payments:** Stripe (live) for trials, renewals and hardware, on our own
  page `/pay/<id>` with Apple Pay, Google Pay, PayPal and Link; webhook at
  `/webhooks/stripe`. Dojo is kept whole as a fallback (`PAYMENTS_PROVIDER=dojo`
  in `.env`). The old PayPal REST checkout code is still present for `/api/paypal/*`.
- **Mail:** SMTP (via the box, relayed through SMTP2GO). From
  `support@vesopaepos.com`; vesopaepos.com is not a verified SMTP2GO sender, so
  the relay rewrites the From to `no-reply@vesopa.com` (per notes of 2026-11-08).
- **Google:** Merchant Center feed `/merchant-feed.xml`, Search Console
  structured data on product pages, Google Customer Reviews opt-in on paid
  hardware orders (merchant 5908472735).
- **Shared assets:** the hardware photos, spec sheets and brochure are made by
  [`tool/make_hardware_photos.py`](../tool/make_hardware_photos.py) and
  [`tool/make_hardware_brochure.py`](../tool/make_hardware_brochure.py); the
  sales catalogue in [`documents/`](../documents) takes prices and product
  facts from this site. The cookie notice (`public/vesopa-cookies.*`) is shared
  by every Vesopa site. The legal pages come from `tool/legal_content.py` /
  `tool/make_legal_pages.py`.
- **Activity log:** every form post and failure goes to `logs/activity/*.jsonl`
  beside the app ([`docs/activity-log.md`](../docs/activity-log.md)).

## APIs and connections

Public base URL **https://vesopaepos.com** (nginx in front of Node on port
**5065**; `SITE_URL` in `.env`). Read from the code on 2026-12-08.

### What this server serves

| Prefix / endpoint | Who calls it | Auth | Code |
| --- | --- | --- | --- |
| `GET /health` | uptime checks, the deploy workflow | none | `src/server.js` |
| `/api/subs`, `/api/subs/plans`, `/api/subs/:id`, `POST /api/subs/:id/:action` (JSON) | admin.vesopa.com (`vesopa_admin/src/apps/web.js`) | `Authorization: Bearer` = `SUBS_SERVICE_KEY` (32+ chars, constant-time compare); `X-Vesopa-Admin` names the actor | `src/routes/subscriptions.js` |
| `POST /webhooks/stripe` | Stripe (live webhook) | `Stripe-Signature` checked against `STRIPE_WEBHOOK_SECRET` over the raw body, 5-minute window | `src/routes/pay.js`, `src/stripe-billing.js` |
| `POST /webhooks/dojo-subscriptions` | Dojo | none; the body is not trusted, the payment id is looked up at Dojo | `src/routes/subscriptions.js` |
| `GET /pay/<pi_or_seti>?k=` | customers' browsers | HMAC link signature (`signatureOk`) | `src/routes/pay.js` |
| `POST /api/paypal/plan`, `/api/paypal/subscription/capture`, `/api/paypal/order`, `/api/paypal/order/capture`; `POST /api/stripe/session`, `GET /api/stripe/return` | the old `/checkout` page (now 301 to `/trial`) | none (browser) | `src/routes/checkout-api.js` |
| `/admin/*` | Vesopa staff | session cookie after OIDC sign-in | `src/admin/` |
| `/account/*` | hardware customers | email link (`ACCOUNT_SECRET`) or OIDC | `src/routes/shop.js` |
| `GET /merchant-feed.xml` | Google Merchant Center (scheduled fetch, once set up) | none | `src/routes/pages.js` |
| `GET /.well-known/apple-developer-merchantid-domain-association` | Apple Pay domain check | none | `src/routes/pay.js` |
| `/robots.txt`, `/sitemap.xml`, `/llms.txt`, `/llms-full.txt`, `/blog/feed.xml` | crawlers, AI bots, feed readers | none | `src/routes/pages.js`, `src/routes/blog-pages.js` |
| Forms: `POST /request-demo`, `/contact`, `/job-enquiry`, `/book-training`, `/try` | visitors | in-memory rate limit | `src/routes/forms.js` |

### What it connects to

| Service | Host | Direction | Auth (names only) | Code |
| --- | --- | --- | --- | --- |
| MySQL/MariaDB `vesopa_eposdb` | `DB_HOST`:`DB_PORT` (same box) | this site reads/writes | `DB_USER`, `DB_PASSWORD` in `.env` | `src/db.js` |
| ... its own tables | | read/write | | `demo_request`, `customer_message`, `career_request`, `training_request`, `trial_signup`, `admin_table`, `backoffice_users`, `paypal_*`, `stripe_payments`, `web_plans`, `web_subscriptions`, `web_sub_invoices`, `web_sub_events`, `web_hw_orders`, `web_account_tokens`, `blog_posts`, `media_files`, `office_payments`, `office_contact_log` |
| ... back-office tables (owned by `vesopa_server`) | | read, plus admin edits | | `offices`, `bo_clarks` (till sub-users), `epos_orders`, `epos_payments` (dashboard), `bo_till_seats`, `bo_licence_limits` (venue sync) |
| Back office (`vesopa_server`) | backoffice.vesopaepos.com | no HTTP calls; shared database only, and links out to it (`BACKOFFICE_URL`) | none | `src/config.js` |
| auth.vesopa.com, OIDC sign-in | `VESOPA_AUTH_ISSUER` (default https://auth.vesopa.com) | this site -> auth (authorize, token, JWKS) | `/admin`: `VESOPA_AUTH_ADMIN_CLIENT_ID` / `_SECRET`, `VESOPA_ADMIN_DOMAIN`; `/account`: `VESOPA_AUTH_ACCOUNT_CLIENT_ID` / `_SECRET` | `src/vesopa-oidc.js`, `src/admin/vesopa-auth.js`, `src/routes/shop.js` |
| auth.vesopa.com, venue provisioning | `POST /api/app/venues/provision` | this site -> auth (script only) | HTTP Basic with the admin client id/secret | `src/vesopa-venues.js`, `scripts/provision-venue-orgs.js` |
| admin.vesopa.com (`vesopa_admin`) | admin.vesopa.com | admin -> this site (`/api/subs*`); admin pauses venue tills on suspension | `SUBS_SERVICE_KEY` (same value both sides) | `src/routes/subscriptions.js` |
| Stripe (live) | https://api.stripe.com; browser loads https://js.stripe.com/v3/ | this site -> Stripe (customers, PaymentIntents, SetupIntents, off-session charges); Stripe -> `/webhooks/stripe` | `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY`, `STRIPE_WEBHOOK_SECRET` (set by `tool/stripe_vesopaepos_live.py`, copies in `.env.stripe` at the repo root) | `src/stripe-billing.js`, `src/stripe.js`, `src/billing.js` |
| PayPal | through Stripe on `/pay` (PayPal as a Stripe payment method); old REST client: https://api-m.paypal.com or sandbox | this site -> PayPal (old checkout only) | `PAYPAL_ENV`, `PAYPAL_CLIENT_ID`, `PAYPAL_CLIENT_SECRET` | `src/paypal.js`, `src/payments.js` |
| Dojo (fallback provider) | `DOJO_BASE_URL` (default https://api.dojo.tech), checkout https://pay.dojo.tech | this site -> Dojo; Dojo -> `/webhooks/dojo-subscriptions` | `DOJO_SUBS_KEY` (used when `PAYMENTS_PROVIDER=dojo`) | `src/dojo-billing.js` |
| Google Merchant Center | merchant 5908472735 | Google fetches `/merchant-feed.xml` | `GOOGLE_MERCHANT_ID`; SFTP/Cloud Storage details in `.env.google-merchant` (repo root) | `src/hardware-catalogue.js`, `src/routes/pages.js` |
| Google Customer Reviews | https://apis.google.com/js/platform.js | customer's browser -> Google on the paid order page | merchant id | `views/hardware-order.ejs`, `views/partials/gcr-badge.ejs` |
| Google Fonts | fonts.googleapis.com | admin pages' browsers | none | `views/admin/` |
| Mail (SMTP) | `SMTP_HOST`:`SMTP_PORT`; on the box mail leaves through the SMTP2GO relay (per notes of 2026-11-08) | this site -> SMTP | `SMTP_USER`, `SMTP_PASSWORD`; From `MAIL_FROM`, enquiries to `MAIL_TO` | `src/mailer.js`, `src/emails/` |
| Microsoft Store, go.vesopa.com | links only | none | none | `src/vesopa-apps.js` |

## Structure

```
vesopa_web/
  package.json              name, version 1.0.0, scripts: start, dev, test
  ecosystem.config.cjs      pm2 config (fork mode, port 5065). NOTE: names the app
                            "vesopa_web"; live pm2 is "vesopaepos.com"
  .env.example              settings template (out of date, see What's left)
  deploy.sh / deploy.ps1    old one-command deploys (Mac / Windows) to the OLD
                            box; see Deploy
  schema.sql                enquiry tables, backoffice_users, admin_table,
                            paypal_*, stripe_payments, trial_signup
  schema_admin.sql          web_plans, office_payments, office_contact_log,
                            blog_posts, media_files
  schema_admin_contributor.sql, schema_admin_vesopa.sql
                            column changes: Contributor role, Vesopa sign-in
  schema_shop.sql           web_hw_orders, web_account_tokens (also created on start)
  schema_subscriptions.sql  web_subscriptions, web_sub_invoices, web_sub_events
  src/
    server.js               Express app: www redirect, compression, body parsers
                            (raw body for /webhooks/stripe), activity log,
                            static files, router mounts, 404 and error pages
    config.js               site constants: contact details, brand colours, defaults
    db.js                   MySQL pool on vesopa_eposdb + transaction helper
    plans-store.js          pricing packages loaded from web_plans, held in memory
    assets.js               cache-busting URLs for static files
    activity_log.js         per-request activity log (shared design across apps)
    mailer.js               nodemailer transport; mail never blocks the visitor
    admin-auth.js           admin sessions (HMAC cookie from .env), bcrypt
    billing.js              picks the payment provider: Stripe, or Dojo
    stripe-billing.js       Stripe customers, PaymentIntents, SetupIntents, off-session charges
    stripe.js               older Stripe Checkout Sessions (old /checkout page)
    dojo-billing.js         Dojo payment intents and refunds (fallback provider)
    paypal.js, payments.js  PayPal plans/orders and recording completed payments
    subscriptions.js        subscription lifecycle: trial, renewals, retries,
                            suspend/resume, emails, sweep
    shop.js                 hardware orders and the customer account
    hardware-catalogue.js   products, VAT, delivery, schema.org Product data,
                            Merchant feed, llms.txt text
    hardware-products.json  THE product data (7 Carav products): prices, photos,
                            stats, features, specs
    feature-icons.json      icons for the product feature cards
    card-machines.js        /card-machines and the Dojo/Teya/Barclaycard pages
    vesopa-apps.js          which Vesopa apps run on which product, with store links
    vesopa-oidc.js          OIDC client for auth.vesopa.com
    vesopa-venues.js        venue -> auth.vesopa.com organisation mapping
    blog-layouts.js         presentation choices for blog posts
    routes/
      pages.js              content pages, /hardware, /card-machines, /download,
                            /checkout (301 to /trial), /payment-status, robots.txt,
                            sitemap.xml, merchant-feed.xml, llms.txt, llms-full.txt,
                            legacy .php redirects
      forms.js              demo / contact / job / training forms and /try
      subscriptions.js      /trial, /trial/done, /subscribe/*, Dojo webhook, /api/subs*
      shop.js               /hardware/<slug>, checkout, order, invoice, /account
      pay.js                /pay/<id>, /webhooks/stripe, Apple Pay domain file
      checkout-api.js       /api/paypal/* and /api/stripe/*
      blog-pages.js         /blog, /blog/tag/<slug>, /blog/<slug>, /blog/feed.xml
    admin/
      index.js              /admin login, settings, admins; mounts the screens
      vesopa-auth.js        Connect with Vesopa (the only way in)
      dashboard.js          income and till activity, the chase queue
      offices.js            customer offices, payments, extend, reminders, collection CSV
      plans.js              pricing packages editor
      requests.js           demo/support/training/job enquiries, approve demo
      users.js              back-office logins and till sub-users (clerks)
      blog.js               blog and product-update posts
      files.js              file manager (public/uploads)
      sanitise.js           HTML allowlist for blog bodies
      util.js               money and date helpers
    emails/                 HTML mail templates: notification, account-approved,
                            renewal-reminder, subscription, trial-start
  views/                    EJS pages (home, pricing, trial, hardware, product,
                            checkout, order, invoice, pay, account, blog, legal ...)
    partials/               header, footer, v2 home sections, pricing plans,
                            cookie consent, Google Customer Reviews badge
    legal/                  legal, company, complaints, refund, payments-security,
                            acceptable-use, international
    admin/                  admin screens and their partials (shell, charts)
  public/
    library/                CSS/JS: main0.1.0.css (old layout), brand.css (2025
                            colours on top), v2.css/v2.js/v2-motion.*, shop.css,
                            cart.js, jQuery, owlcarousel
    assets/                 images: logo, brand, v2/ (product photos, spec/ PDFs,
                            brochure, screens, icons), app store badges, etc.
    admin-library/, admin-assets/   admin panel CSS/JS and icons
    app/                    installers; on the server only (docs/release-binaries.md)
    uploads/                admin uploads; on the server only
    vesopa-cookies.*        the shared cookie notice
    manifest.json, sw.js    PWA manifest and service worker
  scripts/
    provision-venue-orgs.js make every venue an auth.vesopa.com organisation
                            (dry run by default, --apply)
  test/                     node:test: blog tags, product JSON-LD and Merchant
                            feed, Vesopa sign-in, venue organisations
  docs/
    release-binaries.md     how the /download installers are uploaded
    original-assets/        images kept from the PHP site
  design/project/           Claude Design canvas source (Main, Hardware, Pricing,
                            Admin) from 2026-10-24; not deployed
  logs/                     activity log output (generated)
  node_modules/             generated by npm install
```

## Build, run and test

```bash
npm install
cp .env.example .env     # then fill in DB, SESSION_SECRET, SMTP, Stripe, auth
mysql -u root -p vesopa_eposdb < schema.sql   # and the other schema*.sql
npm start                # or: npm run dev  (node --watch)
npm test                 # node --test "test/*.test.js"
```

No build step: pages are server-rendered EJS and the browser assets are plain
CSS and JS. Node v22 (see [`docs/dev-environment-setup.md`](../docs/dev-environment-setup.md)).
`.env` is gitignored. Nothing in `src/` holds a credential. Settings the code
reads: DB_*, SESSION_SECRET, ACCOUNT_SECRET, SMTP_*, MAIL_FROM, MAIL_FROM_NAME,
MAIL_TO, SITE_URL, BACKOFFICE_URL, VAT_NUMBER, PAYMENTS_PROVIDER, STRIPE_*,
DOJO_BASE_URL, DOJO_SUBS_KEY, PAYPAL_*, SUBS_SERVICE_KEY, VESOPA_AUTH_ISSUER,
VESOPA_AUTH_ADMIN_CLIENT_*, VESOPA_AUTH_ACCOUNT_CLIENT_*, VESOPA_ADMIN_DOMAIN,
GOOGLE_MERCHANT_ID, ACTIVITY_LOG_DIR. Merchant Center SFTP/Cloud Storage
details are in `.env.google-merchant` at the repo root (gitignored).

## Deploy

Current route (the live site is on the Hestia box):

- **GitHub Actions > "Back office - patch"**
  ([`.github/workflows/backoffice-patch.yml`](../.github/workflows/backoffice-patch.yml)),
  target **`website`**, files = paths under `vesopa_web`, confirm = `deploy`.
  Each file on the server must match git just before its last change; each is
  backed up beside itself, then the app must load, pm2 restarts
  `vesopaepos.com`, and `/health` must answer, or the backups go back. Used for
  the 2026-11-19 deploy (06:06, healthy) and the hardware/Stripe work after.
- **[`tool/deploy_vesopaepos_site.py`](../tool/deploy_vesopaepos_site.py)**
  `--check` / `--base <commit>`: sends every vesopa_web file changed since a
  base commit, after checking the server's copies match that base. Backups in
  `/home/vesopasoftware/backups/vesopaepos.com-<stamp>.tgz`; roll back with
  `tar -xzf ... -C <app>` then `pm2 restart vesopaepos.com` as `vesopasoftware`.
- Related one-off tools: [`tool/stripe_vesopaepos_live.py`](../tool/stripe_vesopaepos_live.py)
  (live Stripe webhook, wallet domains, keys; never prints a key),
  [`tool/deploy_subscriptions.py`](../tool/deploy_subscriptions.py),
  [`tool/deploy_vesopaepos_account_connect.py`](../tool/deploy_vesopaepos_account_connect.py),
  [`tool/deploy_websites_cookie_notice.py`](../tool/deploy_websites_cookie_notice.py).

Old route, **do not use as is**: `deploy.sh` (rsync from the author's Mac,
`--schema`, `--db-push`, `--db-pull`, `--restart-only`, `--logs`) and
`deploy.ps1` (tar over scp from Windows; overwrites and adds but never deletes)
still point at the old AWS box, `/home/vesopa/web/...` and pm2 name
`vesopa_web`. Their rules still hold for any new script: never sync `.env*`,
`public/uploads`, `public/app`, `public/downloads`, `backup`; the db flags move
only this site's tables (`demo_request customer_message career_request
training_request backoffice_users admin_table paypal_subscriptions
paypal_transactions`).

Installers for `/download` (`public/app/`) are uploaded to the server by hand:
[`docs/release-binaries.md`](docs/release-binaries.md). App releases in general:
[`RELEASING.md`](../RELEASING.md) (it has no website section).

## Routes

| Method | Path | Purpose |
| --- | --- | --- |
| GET | `/health` | Liveness check |
| GET | `/`, `/pricing`, `/about`, `/help`, `/download`, `/training`, `/career`, `/privacy`, `/terms`, `/refund`, `/cookies`, legal pages | Content pages |
| GET | `/hardware`, `/hardware/<slug>` | Shop and product pages (features, spec, spec sheet, "Runs Vesopa") |
| GET/POST | `/hardware/checkout`, `/hardware/order/<id>` (+ `/invoice`, `/retry`, `/cancel`) | Hardware checkout, order, printable invoice |
| GET/POST | `/account`, `/account/login`, `/account/verify`, `/account/auth/vesopa/*` | Customer account (email link or Vesopa sign-in) |
| GET/POST | `/trial`, `/trial/done`, `/trial/retry`, `/trial/cancel`, `/subscribe/*` | 14-day trial and subscription payments |
| GET | `/pay/<id>?k=` | Our Stripe payment page |
| POST | `/webhooks/stripe`, `/webhooks/dojo-subscriptions` | Payment webhooks |
| GET/POST | `/api/subs*` | Subscriptions API for admin.vesopa.com (service key) |
| POST | `/api/paypal/*`, `/api/stripe/*` | Older checkout endpoints |
| GET | `/checkout` | 301 to `/trial` (since 2026-12-01) |
| GET | `/card-machines`, `/dojo-compatible-epos`, `/teya-compatible-epos`, `/barclaycard-compatible-epos` | Compatibility pages (`/…-compatible-pos` 301) |
| GET | `/blog`, `/blog/tag/<slug>`, `/blog/<slug>`, `/blog/feed.xml` | Blog (old `?tag=` 301s) |
| GET | `/robots.txt`, `/sitemap.xml`, `/merchant-feed.xml`, `/llms.txt`, `/llms-full.txt` | Crawlers, Google Merchant, AI bots |
| POST | `/request-demo`, `/contact`, `/job-enquiry`, `/book-training`, `/try` | Enquiry forms |
| GET/POST | `/admin/*` | Staff panel |

The PHP `.php` URLs 301 to their replacements.

## Status (done and live)

- 2026-08/09: PHP port live; Contributor role in admin (2026-08-27); five apps
  on the download page and a one-field trial (2026-09-17).
- 2026-09-22: "Connect with Vesopa" is the only way into `/admin`; venues as
  auth.vesopa.com organisations.
- 2026-10-03: shared cookie notice.
- 2026-10-24: new home sections (accreditation band, payments and cashback,
  online ordering, rewards and apps, hardware teaser), `/hardware` shop,
  customer account, invoices, subscriptions with retries and suspension,
  socials in the footer and schema.org `sameAs`. Live that evening.
- 2026-11-08: Stripe live for the site's own payments on `/pay`; full policy set.
- 2026-11-19: product markup for Google (delivery, returns), blog tags as own
  pages, `www` 301. Deployed live 06:06.
- 2026-11-30 / 2026-12-01: Carav product range (7 products, OCOM retired with
  301s), Merchant feed, llms.txt, Vesopa-branded photos, spec sheets and
  brochure, apps on product pages, features and specs, Google Customer Reviews,
  Stripe saved cards for trials (no £1 charge), `/checkout` retired,
  card-machine pages. Live (checked 2026-12-08: `/health`, `/llms.txt`,
  `/card-machines`, `/merchant-feed.xml` 200; `/checkout` 301; product pages
  show Features, "Runs Vesopa" and the review opt-in script).
- Nothing in `vesopa_web` is committed but undeployed as far as checked; no
  uncommitted changes on 2026-12-08.

## What's left

- [ ] Merchant Center: replace the "Merchant API" source (0 products) with a file source on `https://vesopaepos.com/merchant-feed.xml`, feed label GB, United Kingdom only, daily fetch. Source: OWNER-REQUESTS.md, 2026-12-01. Waits on: owner.
- [ ] Search Console: press "Validate fix" for the merchant listings and page-indexing issues. Source: OWNER-REQUESTS.md, 2026-11-19. Waits on: owner.
- [ ] Shipping weight: if the Merchant Center account's shipping is weight-based, the kitchen screen and the kiosk need a weight (no weight in `hardware-products.json` for any product). Source: OWNER-REQUESTS.md, 2026-11-19 (written for the old OCOM range). Waits on: owner.
- [ ] Carav cost prices not recorded (no price list or invoice found). Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: owner.
- [ ] Product ratings/reviews in markup: only once real Google Customer Reviews surveys come in; the badge shows "no rating available" until then. Source: OWNER-REQUESTS.md, 2026-12-01. Waits on: Google (customers' surveys).
- [ ] Verify vesopaepos.com as a sender domain in SMTP2GO, then remove the From rewrite to `no-reply@vesopa.com` on the box. Source: memory note vesopa-com-mail-routing, per notes of 2026-11-08. Waits on: owner.
- [ ] Cancel the test sign-up id 1 "TEST Vesopa QA (delete me)" in admin if it still exists. Source: docs/plans/2026-10-24-cashback-subscriptions-hardware.md, 2026-10-24 (not confirmed either way). Waits on: owner/code.
- [ ] Tick off the 2026-10-24 plan: items 2-6 and 8 are unticked though the site work is live; the vesopasoftware.com side (pricing and hardware there) is not part of this folder. Source: docs/plans/2026-10-24-cashback-subscriptions-hardware.md. Waits on: code.
- [ ] Update or retire `deploy.sh`, `deploy.ps1` and `ecosystem.config.cjs`: they name the old box, `/home/vesopa/...` and pm2 `vesopa_web`; live is pm2 `vesopaepos.com` under `vesopasoftware`. Source: this README, 2026-12-08. Waits on: code.
- [ ] Bring `.env.example` up to date (missing STRIPE_WEBHOOK_SECRET, PAYMENTS_PROVIDER, DOJO_*, SUBS_SERVICE_KEY, VESOPA_AUTH_*, ACCOUNT_SECRET, VAT_NUMBER, GOOGLE_MERCHANT_ID, ACTIVITY_LOG_DIR). Source: this README, 2026-12-08. Waits on: code.
- [ ] Sales catalogue (in `documents/`, uses this site's prices): tagline TBC, Pontardawe RFC's approval to be named, domains/hosting pricing, and a check that plan prices match live `/pricing`. Source: OWNER-REQUESTS.md "Sales material", 2026-11-21. Waits on: owner.

## Handover notes

### Design

The markup started as the PHP site's markup: the rendered DOM was identical on
all ten original content pages, with the stylesheet and images copied across.
Asset URLs became root-absolute, the copyright year is computed, and the
duplicated pricing-card block is one partial. Since 2026-10-24 new sections and
pages are added on top ("add, don't remove", owner); headings use Sora (the
logo keeps its own font).

Branding is the 2025 logo: green-and-black wordmark, `theme_color` `#a5c715`.
`main0.1.0.css` still holds the old purple (`#8a3393`) and owns all layout;
`brand.css` loads after it and changes colour and type only, then `v2.css`.
Keep that order. The old hero video `public/assets/logo/file.mp4` is purple.

### What the port fixed (do not reintroduce)

- **Checkout never completed** in the PHP: every `INSERT` was commented out and
  success depended on a row id those inserts would have made. Payments are now
  captured server-side, recorded, and shown on a receipt page.
- **Admin login was injectable** (`" OR "1"="1`), passwords were plaintext and
  the session key was committed. Now: parameterised queries, bcrypt, one
  HMAC-signed cookie keyed from `.env`; plaintext rows were re-hashed on first
  login.
- **Subadmins could manage admins** through open endpoints.
- **Customer passwords were printed on screen** in the approved-accounts list.
- **Stored XSS** in the admin panel. Blog bodies now go through `src/admin/sanitise.js`.
- **Training bookings stored `0000-00-00`.** `datetime-local` is a wall-clock
  value with no timezone: do not round-trip it through UTC.
- **Database errors were shown to visitors.**
- No 404 page, no rate limiting on forms, no `robots.txt` for `/admin`, and a
  sitemap on the wrong domain.
- **The service worker cached nothing** but intercepted every request.

Not carried over: `app_server/` and `apis/` (old till/mobile API on a dead
`u345429484_*` database, replaced by `vesopa_server`), and the unused
`<stripe-buy-button>` markup.

### Traps

- pm2 must run in **fork** mode with one instance: the form rate limiter counts
  in memory, so cluster mode would multiply the limit.
- `public/app` and `public/uploads` exist only on the server. A sync with
  `--delete` that does not exclude them deletes the installers and blog images.
- Installer file names contain a space (`VesopaEPOS Installer.exe`,
  `Vesopa EPOS.apk`); keep them exactly or the `/download` links break.
- `offices` is the billing source of truth for back-office customers; the older
  `subscriptions`/`subscription_invoices` tables in the shared database were
  never used. Web subscriptions are separate (`web_subscriptions`).
- A payment already started keeps its own provider (Stripe or Dojo) even if
  `PAYMENTS_PROVIDER` changes.
- Product photo URLs carry `?v=20261201` so Merchant Center refetches them;
  change the stamp when photos change.
- The Stripe webhook needs the raw body: `server.js` keeps it only for
  `/webhooks/stripe`.
