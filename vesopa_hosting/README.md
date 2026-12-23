# Vesopa Hosting (Vesopa Cloud)

Vesopa Hosting is the web shop and control panel for domains, web hosting and
business email. Customers search and buy domains, buy a hosting or email plan,
pay, and then run everything from one panel: domains and DNS, websites and
SSL, mailboxes and webmail, files, a terminal, databases, one-click apps and
Node processes, invoices and support tickets. HestiaCP does the work on the
server, but customers never see it. Staff use the admin at `/admin`. The
current product runs at **cloud.vesopa.com** on the Vesopa Cloud box (pm2 app
`cloud.vesopa.com`, port 20001 behind nginx). An older copy still runs at
**hosting.vesopaepos.com** (old box, pm2 app `vesopa_hosting`, port 5075).
The site is in English and Bangla (`/bn/...`) and sells in GBP, USD, CAD and
taka offers for Bangladesh. Node 22 (`.nvmrc`: v22.22.2), Express 5, EJS,
mysql2, nodemailer, ws, pm2. No build step. `package.json` version: **1.0.0**
(the number is never bumped; use git history for what changed).

> **Standing rule (owner, docs/OWNER-REQUESTS.md):** "Do not alter coding in
> cloud Vesopa or mailbox, only create everything being a user." Do not deploy
> code to cloud.vesopa.com, and do not change Exim, Hestia or the mail set-up,
> unless the owner asks for that change. Create accounts, mailboxes and
> domains through the panel as a customer would. See
> [../docs/OWNER-REQUESTS.md](../docs/OWNER-REQUESTS.md).

## How it fits with the other Vesopa apps

| Talks to | How | What for |
| --- | --- | --- |
| **auth.vesopa.com** (`vesopa_auth`) | OpenID Connect, client `vesopa-cloud` ([src/vesopa_oidc.js](src/vesopa_oidc.js), [src/routes/vesopa-sso.js](src/routes/vesopa-sso.js)) | The only sign-in for customers and staff. The client needs `allow_self_enroll = 1` (auth `schema_020`). [schema_vesopa_auth.sql](schema_vesopa_auth.sql) adds the link columns on this side. |
| **HestiaCP** on the same Cloud box (hidden panel at `panel.vesopa.com:2083`) | Hestia API ([src/integrations/hestia.js](src/integrations/hestia.js)), phpMyAdmin hand-off ([src/integrations/hestia-sso.js](src/integrations/hestia-sso.js)) | Users, packages, web domains, DNS zones, mail domains, databases, certificates. Our own `v-*` commands live in [hestia-installer-script/bin](hestia-installer-script/bin). |
| Three root brokers on the box | Unix sockets ([terminal/](terminal/), [files/](files/), [apps/](apps/)) | Shell, file manager, app installs and Node runtimes, each run as the customer. |
| **Roundcube / Dovecot** at `mail.vesopa.com` | Signed single-use link + Roundcube plugin ([webmail/](webmail/), [src/webmail-sso.js](src/webmail-sso.js)) | One-click webmail from the panel. |
| **DomainNameAPI** (registrar, reseller account) | [src/integrations/domainnameapi.js](src/integrations/domainnameapi.js) | Search, register, transfer, contacts. Balance is checked before a sale ([src/registrar-funds.js](src/registrar-funds.js)). |
| Payment gateways | [src/integrations/](src/integrations/): `sslcommerz.js` (via BosheBoshe), `stripe.js`, `paypal.js`, `btcpay.js` (our BTCPay at pay.vesopaepos.com) | Checkout, IPN/return, reconciler in [src/jobs.js](src/jobs.js). |
| **admin.vesopa.com** (`vesopa_admin`) | Calls `/api/admin/...` here with `ADMIN_SERVICE_KEY` ([src/routes/admin_api.js](src/routes/admin_api.js), since 2026-10-05) | Lists hosting services and suspends or restores one. |
| **Vesopa AI** | [src/ai/](src/ai/) (DeepSeek, Gemini TTS, Bedrock adapters) | Website assistant, Cloud assistant and Vesopa Studio. `src/ai/vesopa_ai.js` is a copy kept in sync by `tool/sync-ai-client.sh` at the repo root; `vesopasoftware/server/lib/vesopa_ai.cjs` is the other copy. |
| Back office online menu (`vesopa_server`) | Shown on customer domains through the "Show another website here" reverse proxy (2026-10-19) | e.g. pontardawerfcmenu.vesopa.com shows menu.pontardawerfc.com. |
| ipwho.is | Server-side only ([src/geo.js](src/geo.js)) | First-visit currency and language. |
| BulkSMSBD | [src/integrations/bulksmsbd.js](src/integrations/bulksmsbd.js) | SMS to Bangladeshi mobiles from `/admin/sms` (2026-10-29). |
| SMTP at `mail.vesopa.com` as `no-reply@vesopa.com` | [src/mailer.js](src/mailer.js) | All customer email. Per notes of 2026-11-08 the box cannot send on port 25, so outbound mail relays through SMTP2GO. |
| MySQL/MariaDB | [src/db.js](src/db.js) | Its own database (`vesopa_hostingdb` locally). It shares no tables with other apps. |

Customers' sites (for example pontardawerfc.com, member.pontardawerfc.com,
arpi.site) and their DNS zones live on this box as Hestia users.

## APIs and connections

### What it serves

One Express process. It listens on `PORT` (default 5075; 20001 on the Cloud
box) on `127.0.0.1` behind nginx. Public base URL: `https://cloud.vesopa.com`
(`SITE_URL`); the older copy at `https://hosting.vesopaepos.com`.

| Prefix | Code | Main endpoints | Who calls it | Auth |
| --- | --- | --- | --- | --- |
| `/`, `/bn/...` | `routes/pages.js`, `domains.js`, `legal.js`, `cart.js` | public pages, `/domains/*`, `/cart`, `/checkout`, `/lang/:code`, `/currency/:code`, `/i18n/:file`, `sitemap.xml`, `robots.txt` | browsers | none; cart is a cookie |
| `/login`, `/auth/vesopa/*`, `/admin/auth/vesopa/start` | `routes/vesopa-sso.js`, `auth-routes.js` | `/login`, `/auth/vesopa/start`, `/auth/vesopa/callback`, `/auth/vesopa/enabled`; old `/register`, `/verify/:token` behind `VESOPA_AUTH_PANEL_ONLY=off` | browsers | OIDC with auth.vesopa.com |
| `/api/domains` | `routes/domains-api.js` | `POST /check`, `POST /suggestions`, `GET /catalogue` | the site's own scripts | none (rate limited) |
| `/pay` | `routes/pay.js` | `POST /pay/:id/start`, `GET /pay/return` (SSLCommerz), `/pay/stripe/return`, `/pay/paypal/return`, `/pay/crypto/return`, `POST /pay/crypto/webhook` (BTCPay), `POST /pay/ipn` (SSLCommerz), `/pay/mock/:tranId` (mock only) | browsers and gateways | gateway signatures (`SSLCZ_API_SECRET`, `BTCPAY_WEBHOOK_SECRET`); Stripe and PayPal are read back by API, no webhook |
| `/panel` | `routes/panel*.js` | the customer panel | signed-in customers | signed session cookie (`SESSION_SECRET`) + CSRF |
| `/panel/live` (WebSocket) | `src/panel-live.js` | live status for provisioning, setup runs, notifications | panel pages | session cookie |
| `/panel/terminal/ws` (WebSocket) | `src/terminal.js` | the web terminal | terminal page | session cookie, active hosting |
| `/admin` | `routes/admin.js` | staff admin | staff | Vesopa sign-in matched to `hosting_admins`; `ADMIN_SESSION_SECRET` |
| `/api/admin` | `routes/admin_api.js` | `GET /services`, `POST /services/:id/suspend`, `POST /services/:id/unsuspend` | admin.vesopa.com | `ADMIN_SERVICE_KEY` (constant-time compare), person named in `X-Vesopa-Admin` |
| `/ai` | `routes/ai.js` (mounted only when an AI key is set) | `GET /session`, `POST /turn`, `/speak`, `/hear`, `/forget`, `/import`, `/build/turn`, `/build/render`, `/build/photos`, `GET /build/domains`, `/build/source`, `GET+POST /build/draft`, `POST /build/publish` | the assistant widget and Studio | widget token per turn; publishing needs a signed-in customer with hosting |
| `/build` | `routes/build.js` | Vesopa Studio page, `/build/frame`, `/build/site.css` | browsers | public; publish needs sign-in |

### What it connects to

| Service | Host | Direction | Auth (names only) | Code |
| --- | --- | --- | --- | --- |
| HestiaCP API | `HESTIA_HOST:2083/api/` (same Cloud box) | out | `HESTIA_ADMIN_USER` + `HESTIA_ADMIN_PASSWORD` or `HESTIA_API_KEY`; this server's IP on Hestia's API allow list | `src/integrations/hestia.js` |
| phpMyAdmin / phpPgAdmin hand-off | `HESTIA_PMA_URL`, `HESTIA_PGA_URL` | browser redirect | `HESTIA_SSO_KEY` | `src/integrations/hestia-sso.js` |
| Terminal, files, apps brokers | Unix sockets `/run/vesopa-terminal/broker.sock`, `/run/vesopa-files/broker.sock`, `/run/vesopa-apps/broker.sock` (`*_SOCKET`) | out (local) | socket file permissions; brokers run as root | `src/terminal.js`, `src/files.js`, `src/apps.js` |
| Roundcube webmail | `WEBMAIL_URL` (default `https://mail.vesopa.com`) | browser redirect | `WEBMAIL_SSO_KEY`; mailbox secrets sealed with `MAILBOX_KEY` | `src/webmail-sso.js`, `src/mailbox-vault.js`, `webmail/` |
| auth.vesopa.com | `VESOPA_AUTH_ISSUER` (`https://auth.vesopa.com`) | out (OIDC) | `VESOPA_AUTH_PANEL_CLIENT_ID` / `_SECRET` (client `vesopa-cloud`) | `src/vesopa_oidc.js`, `routes/vesopa-sso.js` |
| admin.vesopa.com | calls in | in | `ADMIN_SERVICE_KEY` | `routes/admin_api.js` |
| MySQL / MariaDB | `DB_HOST:DB_PORT`, database `DB_NAME` (default `vesopa_hostingdb`; the live name is in the server's `.env`, not checked) | out | `DB_USER` / `DB_PASSWORD` | `src/db.js` |
| DomainNameAPI (registrar) | `api.domainresellerapi.com` (live), `ote.domainresellerapi.com` (test) | out | `DNA_RESELLER_ID`, `DNA_API_KEY`, `DNA_API_KEY_TEST`; `DNA_MODE` | `src/integrations/domainnameapi.js` |
| SSLCommerz via BosheBoshe | `SSLCZ_BASE_URL` (bosheboshe.com) | out + IPN in | `SSLCZ_API_KEY`, `SSLCZ_API_SECRET`; `SSLCZ_MODE` | `src/integrations/sslcommerz.js` |
| Stripe | `api.stripe.com` | out | `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY`; `STRIPE_MODE` (separate from the back office's Stripe keys) | `src/integrations/stripe.js` |
| PayPal | `api-m.paypal.com` / `api-m.sandbox.paypal.com` | out | `PAYPAL_CLIENT_ID`, `PAYPAL_CLIENT_SECRET`; `PAYPAL_MODE` | `src/integrations/paypal.js` |
| BTCPay (our own) | `BTCPAY_URL` (pay.vesopaepos.com) | out + webhook in | `BTCPAY_API_KEY`, `BTCPAY_STORE_ID`, `BTCPAY_WEBHOOK_SECRET`; `BTCPAY_MODE` | `src/integrations/btcpay.js` |
| SMTP | `SMTP_HOST` (`mail.vesopa.com`), sending as `MAIL_FROM`; per notes of 2026-11-08 the box relays out through SMTP2GO | out | `SMTP_USER`, `SMTP_PASSWORD` | `src/mailer.js` |
| BulkSMSBD | `bulksmsbd.net/api` | out | `BULKSMSBD_API_KEY`, `BULKSMSBD_SENDER_ID` | `src/integrations/bulksmsbd.js` |
| ipwho.is | `GEO_ENDPOINT` (ipwho.is) | out, server only | none; addresses hashed with `GEO_SALT` | `src/geo.js` |
| Public DNS | `DNS_RESOLVERS` (1.1.1.1, 8.8.8.8) | out | none | `src/nameservers.js` |
| DeepSeek | `api.deepseek.com` | out | `DEEPSEEK_API_KEY` (or `AI_API_KEY` / `AI_BASE_URL`) | `src/ai/llm.js`, `src/ai/vesopa_ai.js` |
| Google Gemini | `generativelanguage.googleapis.com` | out | `GEMINI_API_KEY`, `AI_TTS_API_KEY` | `src/ai/voice.js` |
| Amazon Bedrock (OpenAI-compatible) | per `AI_BASE_URL` | out | `AI_API_KEY` | `src/ai/bedrock.js` |
| Pexels, Unsplash | `api.pexels.com`, `api.unsplash.com` | out | `PEXELS_API_KEY`, `UNSPLASH_ACCESS_KEY` | `src/builder/photos.js` |

Settings templates: [.env.example](.env.example) and
[.env.production.example](.env.production.example). Secrets live only in each
server's `.env` (never in git; deploys never upload it).

## Structure

`node_modules/` is generated by `npm install`. `logs/` is written by pm2. Both
are not tracked.

```
vesopa_hosting/
  package.json              scripts and dependencies (version 1.0.0)
  ecosystem.config.cjs      pm2 config for the OLD box: app vesopa_hosting, fork mode, absolute log paths
  .env.example              local settings template (no secrets)
  .env.production.example   production settings template with comments on every variable
  .env                      local secrets, not in git
  schema.sql                the whole database, idempotent; ends with a collation repair pass
  schema_vesopa_auth.sql    link columns for Vesopa sign-in (customers <-> auth.vesopa.com subject)
  seed.sql                  plans, email plans, starter TLDs, currencies (idempotent)
  deploy-cloud.sh           deploy to cloud.vesopa.com (the current product)
  deploy.sh                 deploy to hosting.vesopaepos.com (the older box)
  Tasks.md                  the owner's task list of 2026-08-30 (see What's left)
  TasksImages/              five screenshots that go with Tasks.md (2026-08-30)
  data/
    dna-rate-card.csv       DomainNameAPI rate card, 715 extensions, read by scripts/import-tlds.js
  src/
    server.js               boot, middleware, CSP nonce, router 204 + X-Vesopa-Location, error pages, listens on PORT (5075 default)
    config.js               constants, terms, company details, MAIL_HOSTNAME, WEBMAIL_URL, free-domain cap
    db.js                   pool, transaction(), activity log, settings cache
    activity_log.js         activity log writer shared with the other Vesopa apps
    auth.js                 signed-cookie sessions, CSRF, single-use tokens
    vesopa_oidc.js          OpenID Connect client for auth.vesopa.com, no dependencies
    webmail-sso.js          signs one-click webmail links
    mailbox-vault.js        the stored secret that makes one-click webmail possible
    currency.js             rates, rounding, formatting, inclusive VAT (vatIncludedIn)
    currency-context.js     which currency this request uses; the switcher route
    geo.js                  server-side ipwho.is lookup, cached and circuit-broken
    countries.js            country list for pickers and phone codes
    pricing.js              base catalogue -> priced catalogue per currency
    tld-markup.js           markup ladder for domain sell prices
    domain-catalogue.js     TLD shelves and filters for the public pages
    coupons.js              discount code rules
    payments.js             gateway list, sessions, reconcile per gateway
    provisioning.js         paid order -> services; materialiseOrder, activateOrder, provisionOrder
    jobs.js                 timer: reconcile payments, finish paid orders, sweep domains
    nameservers.js          public-DNS delegation and MX checks, NS aliases
    domain-reality.js       is a typed domain a real, existing name
    domain-setup.js         the watchable "add a domain" run
    domain-state.js         domain status rules
    domain-linking.js       attach domains to hosting services
    dns-registry.js         registry-side DNS helpers
    registrant-verification.js  registrant email verification state
    registrar-funds.js      refuses a domain sale the reseller balance cannot cover (since 2026-09-22)
    mailboxes.js            mailbox allowance (plan + email plan), counted on the node
    invoices.js             frozen invoices; pdf.js draws them as PDF
    notifications.js        panel notifications
    panel-live.js           WebSocket live channel for the panel (provisioning, setup, status)
    terminal.js             WebSocket side of the web terminal
    files.js                client for the files broker
    apps.js                 client for the apps broker; health() for Node apps
    app-catalogue.js        installable apps (must match apps/broker.py)
    assets.js               cache-busted asset URLs
    icons.js                inline SVG icon set (res.locals.icon)
    http-utils.js           flash, rate limiting, trimming, paging
    mailer.js               SMTP and the one HTML email shell
    emails/                 empty
    data/iana-tlds.txt      IANA list used by domain-reality.js
    i18n/                   index.js (LOCALES, /bn prefix, t/th/tn) and bn/*.json (auth, client, common, panel, public)
    ai/                     Vesopa AI: agent.js, llm.js, rules.js, continuity.js, voice.js, bedrock.js, vesopa_ai.js
    builder/                Vesopa Studio: agent.js (command stream), kit.js, photos.js, publish.js
    integrations/           domainnameapi, hestia, hestia-sso, sslcommerz, stripe, paypal, btcpay, bulksmsbd
    routes/
      pages.js legal.js domains.js domains-api.js   public pages, legal pages, domain pages, search API
      cart.js pay.js setup.js                       basket and checkout, payment journey, post-payment wizard
      auth-routes.js vesopa-sso.js                  sign-in (Vesopa only; old forms behind a flag)
      panel.js panel-mail.js panel-files.js panel-databases.js panel-apps.js   the customer panel
      admin.js admin_api.js                         staff admin; admin.vesopa.com API
      ai.js build.js                                Vesopa AI endpoints; Vesopa Studio pages
  views/
    partials/               header (nav once, rendered twice), footer, head, panel and admin shells, basket columns, cards
    public/                 home, hosting, email, domains (search, pricing, tld, transfer), ssl, offers, build (Studio), cart, checkout, about, contact, support, migration, pay-mock, error
    auth/                   login and the old password screens (kept behind VESOPA_AUTH_PANEL_ONLY)
    panel/                  dashboard, services, domains + DNS, mail, files, terminal, databases, apps, Node apps, runtime, billing, orders, tickets, notifications, settings, setup wizard
    admin/                  dashboard, orders, customers, services, domains, plans, email plans, TLDs, currencies, coupons, tickets, enquiries, servers, SMS, log, settings
  public/
    assets/css/             app, sections, cart, setup, panel, files, terminal, apps, domains, build, assistant, bn (Bangla only)
    assets/js/              app, nav (no-reload router), loadbar, i18n, cart, setup, panel, files, terminal, apps, domain-*, build, assistant
    assets/fonts/           self-hosted Noto Sans Bengali
    assets/img/             apps (Simple Icons, CC0), brand, offers, pay
    assets/studio/site.css  design system for Studio-built sites
    assets/vendor/xterm/    xterm.js for the terminal
    uploads/                admin uploads
    vesopa-cookies.*        the shared Vesopa cookie notice
  terminal/                 root broker for the web terminal: broker.py, systemd unit, README
  files/                    root broker for the file manager: broker.py, systemd unit, README; invoices/
  apps/                     root broker for app installs and Node runtimes: broker.py, systemd unit, README
  webmail/                  Roundcube skin, vesopa_sso plugin, Dovecot master-user config, install scripts, README
  hestia-installer-script/  our fork of HestiaCP's installer, frozen upstream copy, our v-* commands (Node apps, reverse proxy), nginx templates, README
  site-defaults/            default index, suspended page and error pages for new Hestia sites, and their install script
  scripts/                  one-off and maintenance scripts (below)
  test/                     node:test files: ai-policy, onboarding (2026-09-22 fixes), registrar-funds, finish-steps (2026-12-22 fixes)
  tool/ad/                  the Bangla promo videos for the BANGLADESH40 / GoDigital offers: narrate.py, render.py, scripts, timing, audio
  theme_purchased_from_codecanyon/   a bought HTML/WHMCS hosting theme (documentation, html, whmcs); reference only, not served
```

### scripts/

| Script | What it does |
| --- | --- |
| `seed-admin.js` | create or reset the bootstrap admin from `ADMIN_EMAIL` / `ADMIN_PASSWORD` |
| `preflight.js` | go-live check of every external dependency (`npm run preflight`) |
| `check-apps.js` | catalogue vs `apps/broker.py` slug check (`npm run check:apps`) |
| `import-tlds.js` | import the DomainNameAPI rate card into `tlds` |
| `registrar-check.js` | read-only: why checkout refuses to sell a domain (2026-10-05) |
| `reconcile-domains.js` | find domains the registry has and our database does not |
| `fix-domain-contacts.js` | check and fix the registrant on record |
| `adopt-hestia-users.js` | bring accounts that already exist on the node into the panel |
| `create-hestia-packages.sh` | one Hestia package per active plan |
| `add-dns-zone.sh`, `fix-dns-zone.sh` | give a domain its missing zone; fix a zone that SERVFAILs (vesopa.site, 2026-10-10) |
| `force-ssl-sweep.sh` | daily cron on the node: force HTTPS where a certificate exists |
| `migrate-mail-passwords.py` | carry mailbox password hashes from another Hestia box |
| `i18n-extract.js`, `i18n-check.js`, `i18n-wrap.js`, `i18n-unwrapped.js` | Bangla catalogue tooling |
| `migrate-*.sql`, `seed-bangla-plans.sql`, `seed-godigital.sql` | column migrations, Bangla plan text, the GoDigital offer |

Repo-root [../tool/](../tool/) also has many `cloud_*.py` drivers and checks
(`cloud_panel_drive.py`, `cloud_domain_add_drive.py`, `cloud_webmail_drive.py`,
`cloud_ssh.py`, ...) and one-off deploy scripts (`deploy_hosting_checkout.py`,
`deploy_cloud_reverse_proxy.py`, `deploy_cloud_voice.py`, `deploy_hosting_icons.py`).
The SMS install script is
[../deploy/2026-10-21-cloud-sms/install.sh](../deploy/2026-10-21-cloud-sms/install.sh).

## Build, run, test and deploy

### Run locally

```bash
npm install
cp .env.example .env          # then fill in DB_USER, DB_PASSWORD and the secrets
openssl rand -hex 32          # SESSION_SECRET
openssl rand -hex 32          # ADMIN_SESSION_SECRET

mysql -u root -p -e "CREATE DATABASE vesopa_hostingdb CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;"
mysql -u root -p vesopa_hostingdb < schema.sql
mysql -u root -p vesopa_hostingdb < seed.sql

npm run seed:admin            # reads ADMIN_EMAIL / ADMIN_PASSWORD from .env
npm run dev
```

- Site: <http://localhost:5075>
- Admin: <http://localhost:5075/admin>

`schema.sql` and `seed.sql` are both idempotent. Re-run either at any time.
With no credentials every integration runs in mock mode (see *Mock, test and
live* below), so the whole flow works locally.

### Checks and tests

```bash
node --test test/             # the three node:test files (there is no npm test script)
npm run check:apps            # catalogue and broker agree
npm run i18n:check            # Bangla complete and sound (exit 1 if not)
npm run preflight             # on a server: every external dependency answers
```

### Deploy

There is no GitHub Actions workflow for this app. `backoffice-patch.yml`
targets only the back office and vesopaepos.com (`website` = `vesopa_web`), and
`go-recon.yml` only reads the Cloud box. [../RELEASING.md](../RELEASING.md) does
not cover it. Deploys are by script, over SSH, from a machine with bash (Git
Bash on Windows). Remember the owner's rule above before deploying anything.

**Two servers, two scripts.** They are not interchangeable and neither has been
taught the other's addresses on purpose. Editing one to reach both would break
deploys of whichever site it was not pointed at that day.

```bash
./deploy-cloud.sh                 # cloud.vesopa.com (root@34.63.118.67, app dir /home/vesopasoftware/web/cloud.vesopa.com/private/nodeapp)
./deploy-cloud.sh --schema        # also applies schema.sql
./deploy-cloud.sh --brokers       # also installs/refreshes the three root brokers
./deploy-cloud.sh --restart-only  # just restart pm2
./deploy-cloud.sh --logs          # tail the right pm2 files (out-0.log, error-0.log)

./deploy.sh                       # hosting.vesopaepos.com (root@3.72.113.21), the older box
./deploy.sh --schema | --seed-admin | --restart-only | --logs
```

- `deploy.sh` has `LOCAL_APP` hard-coded to the old Mac path
  `/Users/onzep/development/Vesopa/vesopa_hosting`. It will not run unchanged on
  the Pontardawe PC.
- Recent changes went out as targeted file deploys with a backup first, such
  as `python tool/deploy_hosting_checkout.py` (2026-10-10): it checks that each
  live file is still the expected version, backs up the app to
  `/home/vesopasoftware/backups/<file>.tgz`, uploads (never `.env`) and runs
  `pm2 restart cloud.vesopa.com` as `vesopasoftware`.
- `--brokers` is opt-in rather than part of every deploy: restarting them drops
  every open terminal and file-manager session on the machine. Run it when
  `terminal/`, `files/` or `apps/` has changed, and check what it prints. A unit
  that starts and then dies leaves the panel silently on mock data, which looks
  exactly like everything working.
- **pm2 is per user on the cloud box.** One daemon per Hestia account, as
  `pm2-hestia@<user>.service`. Running pm2 as root there starts a *second* copy
  of the app beside the running one and the two fight over the port. Everything
  goes through `su - vesopasoftware`. On the older box every pm2 command names
  `vesopa_hosting` explicitly. Never `pm2 restart all`: unrelated applications
  (the EPOS API and the main site) share that account.
- **Never re-run `v-add-nodejs-app` to restart something.** It regenerates
  `.env` with a two-line stub. It has wiped a 57-setting file and left the app
  crash-looping on a missing `DB_USER`. Restore the file and `pm2 restart`.
- nginx needs a server block proxying the site's name to the app's port:
  `127.0.0.1:5075` on the older box, `127.0.0.1:20001` on the cloud one.
- On a server `APPS_MODE=live` must be set. `npm run preflight` fails if not.
- The jobs timer runs in every process. If this ever runs on more than one node,
  set `JOB_INTERVAL_MINUTES=0` on all but one. Do not use pm2 cluster mode: the
  login rate limiter, pricing cache and geo cache are per process (see
  `ecosystem.config.cjs`).

## Status

Live at cloud.vesopa.com. Dates are from git and the docs.

- 2026-08-30: one-click app installs and an honest Node app page.
- 2026-09-17: every Vesopa domain redirects to HTTPS; Bangladesh pricing in
  taka, Bangla texts, the BANGLADESH40 offer page; Bangla across the whole site
  (1,065 strings, see [../docs/2026-09-17-bangla-on-cloud-vesopa.md](../docs/2026-09-17-bangla-on-cloud-vesopa.md)).
- 2026-09-18: GoDigital bundle (.site domain + first month of hosting for 381
  taka); Vesopa Studio builds sites section by section with real photos;
  Bangladesh is served Bangla and offered English back; the Bangla adverts.
- 2026-09-22: repo synced with the live server; one provisioning run at a time;
  panel language switch and Buy menu; AI features can be switched off; domain
  sales refused when the reseller balance cannot cover them; only real domains
  on hosting; a domain-only order is a domain, not hosting.
- 2026-10-03: Vesopa AI on DeepSeek (website bar, Cloud assistant, Studio),
  Bangla voice (Gemini TTS), shared cookie notice, tab icon as auth.vesopa.com.
- 2026-10-05: admin API for admin.vesopa.com; `registrar-check.js`.
- 2026-10-10: phone number as a country-code picker; .com registrations retry
  on `ns1/ns2.onzep.uk` when the registry refuses `ns1/ns2.vesopa.com`; zone
  repair scripts. Deployed with `tool/deploy_hosting_checkout.py`.
- 2026-10-19: "Show another website here" (reverse proxy) for any domain.
- 2026-10-29: SMS from the admin (BulkSMSBD). Live state not checked.
- 2026-11-27: dependency security updates only since then.
- 2026-12-22: creating a mailbox no longer ends on a 500 after the mailbox was made,
  and asks the node for half as much; saving a coupon works; attaching a domain
  no longer requests certificates it already has. Not deployed when written.

## What's left

- [ ] Credential clean-up in this folder: the owner has the details (found 2026-12-08). Waits on: owner.
- [ ] Register `ns1.vesopa.com` / `ns2.vesopa.com` as host objects at vesopa.com's registrar, so .com domains can name them without the onzep.uk fallback. Source: commit ff2a53fb, 2026-10-10. Waits on: owner.
- [ ] Keep the DomainNameAPI reseller balance funded, and check the `cost_pence` figures in `seed.sql` against a real invoice (they are estimates; the registrar bills in USD). `node scripts/registrar-check.js` shows why a sale is refused. Source: this README, 2026-08-05; registrar-funds.js, 2026-09-22. Waits on: owner.
- [ ] Ask DomainNameAPI support about the OTE sandbox: a valid `.com` registration fails with `Epp:10001`, and `.co.uk` is not carried. Source: this README, 2026-08-05. Waits on: DomainNameAPI / owner.
- [ ] Ask the accountant about the "we pay this" VAT line on GBP invoices, and whether GBP `vat_percent` should be 0 if not VAT registered. Source: this README. Waits on: owner.
- [ ] Refunds: nothing calls the gateways' refund APIs. Refunds are manual at the gateway and must be worked out from `charged_minor`. Source: this README ("Not built yet"); checked in code 2026-12-08. Waits on: code.
- [ ] Renewal billing: `next_due_at` is set and shown, but no job charges it and no card is stored. Source: this README. Waits on: code.
- [ ] DNS templates (for example one button for Google Workspace MX records). Source: this README. Waits on: code.
- [ ] Python app deploys: advertised in the "vibe code" section beside Node, but there is no Python runtime or installer. Confirm with the owner before that section goes public. Source: this README. Waits on: owner, then code.
- [ ] Marketing email: sold and recorded, flagged `email.manual_setup_required`; no ESP is integrated. Source: this README. Waits on: owner (choose an ESP), then code.
- [ ] Crypto checkout: the old README said "not built", but `src/integrations/btcpay.js` (our BTCPay at pay.vesopaepos.com) is now wired into `payments.js` with a reconcile branch. Check whether `BTCPAY_MODE` is live on the server. Source: this README vs code, 2026-12-08. Waits on: owner / check.
- [ ] Transactional emails in the customer's language: needs the language stored per customer; `withLocale()` in `src/i18n` is the half already written. Source: this README. Waits on: code.
- [ ] Automated tests: only three `node:test` files; the buying flow has been walked by hand. Source: this README. Waits on: code.
- [ ] SMS page (BulkSMSBD, commit 6851ab7f, 2026-10-29): built; that it is deployed and that the key is on the server is not confirmed. Source: git log. Waits on: owner / check. **Built, deploy not confirmed.**
- [ ] allsportcatering.co.uk (hosted on this Cloud box): the go-live run added a `www` A record although `www` already resolved. If a `www` CNAME is there too, delete only the added A record. Source: docs/OWNER-REQUESTS.md, 2026-12-07 (PR #114 adds a check mode). Waits on: owner / check.
- [ ] Tasks.md (2026-08-30) items that the code cannot confirm. Owner to recheck on the live site:
  - [ ] Responsive layout of the screens in `TasksImages/`; a cleaner panel with tips, icons, images and charts. Waits on: owner review.
  - [ ] Hosting section: better UI and more features; a clear "enter" button for a hosting account. Waits on: owner review.
  - [ ] Domains section showing "registering" in a confusing way (a domain-only order fix went in 2026-09-22). Waits on: owner review.
  - [ ] File editor: Cancel and indent buttons, typing landing on the bottom line, phone layout. Waits on: owner test on a phone.
  - [ ] Panel URLs still use numeric ids (`/panel/domains/4`); the owner asked whether that is right. Waits on: owner decision.
  - [ ] "WebSockets for everything": the panel has a live WebSocket channel (`src/panel-live.js`) and a no-reload router, but page loads are still HTTP. Waits on: owner decision.
- Tasks.md items done in code (checked 2026-12-08, not checked on the live site): webmail link is `https://mail.vesopa.com` (`WEBMAIL_URL`); email footer says Vesopa Software Ltd, Baglan, Port Talbot (`src/config.js`); `no-reply@vesopa.com` is `MAIL_FROM` in `.env.example`; the account name in the panel links to `/panel/settings`; country pickers; the iPad terminal scroll fix; MySQL and PostgreSQL databases with one-click phpMyAdmin; mail app config download; one-click mailbox open; catch-all address. "Forgot password" no longer applies: sign-in is Vesopa only.

## Handover notes

Everything below is the original handover, kept as written. The layout list it
used to have is replaced by *Structure* above, and the run and deploy
sections moved up.

### The product decision

We do not give customers cPanel. Like Hostinger, they get one interface we
control, and HestiaCP is an implementation detail they never see. Everything
Hestia can do is reached through `src/integrations/hestia.js` and nothing else
in the codebase knows the node exists.

### What we sell

Three product lines, three tables, three pricing screens in the admin.

| Line | Priced by | Terms | Admin |
| ---- | --------- | ----- | ----- |
| **Hosting** | per account | 1 month, 1 year, 2 years, 3 years | `/admin/plans` |
| **Email** | per mailbox, or per 1,000 contacts | 1 month, 1 year | `/admin/plans/email` |
| **Domains** | per year, per extension | 1–10 years | `/admin/tlds` |

#### The domain catalogue

The `tlds` table carries the **whole DomainNameAPI rate card** — 715 extensions,
imported from `data/dna-rate-card.csv`:

```
node scripts/import-tlds.js --dry      # show what it would do
node scripts/import-tlds.js            # add new ones, refresh costs
node scripts/import-tlds.js --reprice  # also rewrite sell prices from the ladder
```

Costs are quoted in dollars and converted at the USD rate in the `currencies`
table, so a recorded margin and a displayed price never rest on two different
rates. **An extension already in the table keeps its sell price** — only cost and
category are refreshed — because the 23 hand-seeded ones were priced on purpose.
`--reprice` is how you say you meant it.

The markup ladder lives in `src/tld-markup.js` and is shared with the admin's
"reprice from cost" button, so the two cannot disagree.

Every run prints any extension **selling below cost**, and the admin shows the
same count as a red banner on `/admin/tlds` until it is dealt with.

Browsing is at `/domains/pricing` — filters, price bands and an infinite scroll —
with an indexable page per shelf (`/domains/category/tech`) and per extension
(`/domains/tld/agency`). Both are in the sitemap; the filtered views are not.

#### The term ladder

Monthly is deliberately the **dearest** rate; every longer term brings it down.
Annual saves 50%, biennial 57%, triennial 62% — measured against monthly, which
is why lowering the monthly price shrinks the discount shown on all three.

This is not a renewal trick. Each term renews at the price it was bought at, and
the plan card prints that under every price.

#### Three currencies, one price list

The catalogue is priced **once**, in GBP, in the `*_pence` columns. USD and CAD
are that base run through a stored rate and a rounding rule. Nothing is priced
twice by hand — a price change is one edit, not three.

Everything is editable under **Admin → Currencies**: the rate, the rounding, the
VAT treatment, the country mapping, and whether the currency is live at all.

**The rate is stored, not fetched.** There is no FX feed and that is deliberate.
A price that moves on its own cannot be quoted in an email, screenshotted,
cached, honoured after a support call, or reconciled at month end. An admin
changes it and every price moves at that moment — visibly, on purpose, together.

##### Rounding lands on the figure people read

£5.99 × 1.27 = $7.6073, and nobody charges $7.61. Two things fix that:

1. **The rule** turns it into a price a person would write. `charm9` (the
   default) gives $7.59; `charm99` gives $7.99.
2. **It is applied to the per-month figure**, not the term total. A yearly plan
   is *sold* as a total but *shopped* as a monthly rate, so the rate is rounded
   and multiplied back up — $3.79/mo billing $45.48, both of which read like
   prices and agree when the customer multiplies.

`charm99` is available but is **not** the default, because a whole-unit step is
enormous down at the cheap end of this ladder. The 2-year and 3-year rungs are
£2.59 and £2.29 a month, and at 1.27 *both* round to $2.99 under `charm99` — the
longer term would cost the same and save nothing. The currencies screen previews
a real plan and **flags any plan whose term ladder has stopped descending**, in
any currency, from any cause.

| Term | GBP | USD | CAD |
| ---- | --- | --- | --- |
| Monthly | £5.99 | $7.59 | CA$10.29 |
| 1 year | £2.99 | $3.79 | CA$5.09 |
| 2 years | £2.59 | $3.29 | CA$4.49 |
| 3 years | £2.29 | $2.89 | CA$3.89 |

##### When conversion is wrong, type the number

`price_overrides` fixes one field, in one currency, to an exact amount — for a
plan pitched at a US competitor, or a TLD whose wholesale cost is quoted to us
in dollars and does not move with the pound. An override is **not** rounded (an
admin who typed $2.99 meant $2.99) and **clearing the box hands it back to the
converter**, which is the only way back from a pinned price.

Set them on each plan's edit page, or per-currency on `/admin/tlds?currency=USD`.

##### Which currency a visitor sees

1. **What they chose** — a click always beats a guess, and once set the lookup
   never runs again for them.
2. **Where they appear to be** — first visit only, resolved **on the server**.
3. **The default** — everyone else, and anyone whose lookup did not answer.

UK → GBP, Canada → CAD, everywhere else → USD. That mapping is a column on the
currency row, not a `switch` in code, so "and Ireland should see EUR" is an
admin edit.

**The geo lookup never happens in the browser.** `ipwho.is` is called from Node.
A request fired from the page would put a third-party host in the CSP, appear in
every visitor's network tab, be blocked outright by most ad-blockers (leaving
those visitors on the wrong currency), and hand a company we have no agreement
with a log of everyone who opens the site.

One lookup per new address. It is cached in memory, in `geo_cache` (with the
address **hashed**, so the table cannot be read back into a list of visitors),
and in the visitor's own cookie for a year. If `ipwho.is` goes down, a circuit
breaker stops calling it after three failures and serves the default currency —
our availability is not theirs to determine.

#### VAT is included, never added — and it is per currency

**Every price on this site is VAT-inclusive.** The customer pays exactly the
number they were shown; nothing is bolted on at the last screen. On GBP the
basket shows a VAT row marked "we pay this" — it reports the portion inside the
total and deliberately does not change it.

**The arithmetic is not `total × 20%`.** On a £59.88 VAT-inclusive price:

```
net = 59.88 ÷ 1.2 = 49.90
VAT = 59.88 − 49.90 =  9.98      NOT 59.88 × 0.20 = 11.98
```

The naive version overstates VAT by a fifth on every order. `vatIncludedIn()` in
`src/currency.js` is the only place this is worked out.

**A USD or CAD price carries no VAT at all** — `vat_percent` is 0 on those rows,
`vat_pence` is 0 on the order, and no VAT line is drawn anywhere. UK VAT is not
chargeable on these services to a consumer outside the UK, and showing an
American customer a UK VAT figure would be inventing a tax.

Orders store `subtotal_pence` as the **net**, so `subtotal + vat = total` and an
invoice adds up. That is not the same number the basket shows next to
"Subtotal", which is the gross of the lines.

> **Worth a word with your accountant.** Showing a VAT line labelled "we pay
> this" is unusual on a UK invoice: strictly, the customer *is* paying the VAT —
> it is inside the price — and we remit it. The wording is what was asked for
> and the arithmetic underneath is correct either way, but if you are VAT
> registered, the standard invoice wording is "VAT included at 20%". If you are
> **not** VAT registered you should not show a VAT line at all; set GBP's
> `vat_percent` to 0 under Admin → Currencies and it disappears.
>
> The zero rate on USD and CAD is the ordinary place-of-supply treatment for
> digital services to a consumer outside the UK, but it is a column on the
> currency row precisely so an accountant can change it without a deploy.

##### What an order remembers

An order freezes its currency, **the rate that applied that day**, and what it
was worth in the base currency at that rate. None of the three can be re-derived
later: editing the USD rate next month must not retrospectively change what
somebody paid in March, or what March was worth.

That is also why the admin dashboard sums `base_total_pence` and never
`total_pence` — adding $79 to £59 and reporting 138 is the failure this column
exists to prevent. The revenue tile carries a per-currency split underneath it.

#### Discount codes

Real, with limits that hold. `src/coupons.js` owns every rule; the basket, the
re-price on each page load and the checkout transaction all call the same
`evaluate()`.

A code is written **once**, in the base currency, and converted like any other
price — otherwise every campaign becomes three campaigns with three `used`
counters. A percentage needs no conversion and is the same offer everywhere; a
fixed amount and a minimum spend are converted at the currency's own rate, so
"£10 off over £50" reads as "$13 off over $65" and means the same thing to us.

- Percentage or fixed, scoped to `all` / `hosting` / `email` / `domain`
- Minimum spend, expiry, maximum uses, first-order-only
- A fixed code never exceeds what the qualifying lines are worth
- **Redemption is counted inside the checkout transaction** with a
  `WHERE used < max_uses` guard, so two people racing for the last use cannot
  both get it. Losing that race rolls the whole checkout back rather than
  charging one price and recording another.
- A code that fails validation leaves an already-applied code alone — mistyping
  a second code must not silently discard the discount someone already had.

Scope matters commercially: domains are bought in at close to what we sell them
for, so a percentage off "everything" is most of that margin. Managed at
`/admin/coupons`.

#### The buying journey

```
plan button  →  /cart  →  /checkout  →  pay  →  /panel/setup/:id  →  panel
                                                 ├─ claim the free domain
                                                 └─ watch it build, live
```

**Two steps: basket, then checkout.** Choosing anything — a plan, an email plan,
a domain — adds it and shows the basket. The basket's one button goes to the
payment form.

The basket is where the term can still be changed, a domain added, a discount
code applied and the total checked. Everything that is a *question about the
purchase* happens there; checkout only asks for an address and payment.

**Nothing in the basket reloads the page.** Changing the term, the quantity,
removing a line or applying a code posts in the background and swaps the two
columns in place — no scroll jump, no losing your place halfway down a long
basket.

**The browser never works out a price.** It posts the change; the server prices
the basket exactly as it does for a full page load and returns the two columns
already rendered. Patching the numbers client-side would have meant a second
copy of the discount rules, the free-domain rules, the VAT arithmetic and the
term ladder in another language, and the customer would be the one to find the
day the two disagreed.

Every control is a real submit button in a real form, so with JavaScript blocked
or still loading it posts and redirects exactly as it always did. Same route,
same validation, same result — only the reply differs.

The billing period is a **row of tabs, not a dropdown**. Four options is too few
to hide behind a click, and it is the most consequential choice on the page: the
rate halves between its ends. Each tab carries its own per-month price and its
saving, so all four and what they are worth are visible at once. On a phone they
fold to two rows of two rather than shrinking to fit.

Questions about *setup* are asked after payment, in the wizard — a customer who
has decided to buy should not meet a form about DNS on the way to paying.

Everything that was asked before checkout is now asked **after payment**, in the
setup wizard at `src/routes/setup.js`. It has three states and the server picks
which, from the order and the service, never from the URL:

| State | When | What the customer does |
| ----- | ---- | ---------------------- |
| `pay` | order not paid | Nothing. No domain is offered and nothing is provisioned. |
| `domain` | paid, service still at the `domain` step | Claims the free domain, names one they own, or skips. |
| `provisioning` | domain settled | Watches the build, step by step. |

**Marking an order paid no longer provisions it** if a hosting service is still
waiting at the `domain` step — that would answer the domain question with "none"
before the customer ever saw it, and quietly lose them the free domain they are
owed. The admin's "Provision now" button overrides this for the customer who
telephones instead of finishing the wizard.

#### Nothing joins the account until the money does

**Checkout writes an order and its lines. That is all it writes.** No service,
no domain, no mailbox subscription. An unpaid order is a quote.

It did not always work that way, and the old behaviour was worse than untidy: a
customer who reached the payment page and left had a hosting account and a
domain sitting in their panel, and the domain row — `domains.domain` is unique —
held a name nobody had bought, so the next person to genuinely buy it collided
with it.

So the account is built at the moment of payment instead, by
`provisioning.materialiseOrder()`, from the order lines:

```
checkout   orders + order_items                    ← the only rows an unpaid order has
payment    services + domains + email_services     ← materialiseOrder()
           then provisionOrder() makes them real
```

The lines therefore have to carry everything the account needs — `plan_id`,
`email_plan_id`, the term, the units, and the free-domain entitlement as it
stood at the moment of sale. That last one is the reason the entitlement lives
on `order_items` rather than being recomputed later: an admin editing a plan
next week must not change what somebody was sold last week.

**One door, four callers.** `provisioning.activateOrder()` is what every path
that can learn an order is paid goes through — the browser return, the gateway's
IPN, the reconciler, and an admin marking it paid by hand. They used to carry
four copies of the "is a service still waiting for its domain" rule between
them, and three of the four would have been wrong the first time it changed.

**Idempotent by row lock, not by checking first.** `orders.activated_at` is
claimed under `SELECT … FOR UPDATE`. The browser return and the IPN routinely
arrive within milliseconds of each other and both call this; the loser sees the
timestamp the winner wrote and does nothing. A read-then-write would leave a
window, and that window is where a customer gets two hosting accounts for one
payment.

#### The server checks the gateway, because the browser is not evidence

A customer who pays and closes the tab never reaches the return URL. Stripe and
PayPal send no notification of their own. Their money moved and only the gateway
knows it.

So `src/jobs.js` asks. Every pending payment attempt is re-checked against the
gateway that owns it until it settles or its session dies:

| Gateway | How it is checked |
| ------- | ----------------- |
| Stripe | the Checkout Session is retrieved by id; `expired` closes the attempt |
| PayPal | the order is read back — and an `APPROVED` one, which is exactly what a closed tab leaves behind, is captured |
| SSLCommerz | no status endpoint exists through BosheBoshe. Settlement is by signed IPN and signed return; the reconciler only ages the attempt out |

An attempt past `expires_at` — `PAYMENT_SESSION_MINUTES`, 90 by default — is
closed as cancelled, so "nothing has been charged, you can try again" is true
when the customer reads it. The same pass also finishes any order that is paid
but has no `activated_at`, which is the process having been restarted mid-flight.

#### The free domain

**One domain free with any hosting plan bought for 12 months or more.** Never on
the monthly plan: a registration costs real money at the registry the moment it
happens and cannot be handed back, so it must not ride on a term that can be
cancelled after four weeks.

The entitlement is **frozen onto the order line** at the moment of sale
(`order_items.free_domain_eligible`), not recomputed later — an admin editing a
plan must not change what someone was already sold. It is copied onto the
service when the order is paid. `free_domain_claimed` is what stops a second one
being taken; it is set either by the basket zeroing a domain already in it, or
by the wizard, **never both**.

Which extensions qualify is a **price cap, not a list** — `tldQualifiesFree()`
in `src/config.js`. A list has to be edited every time a TLD is added and the
day someone forgets is the day a £39.99 `.io` is given away with a £35.88 plan.

Both the register **and the renewal** price must be inside the cap. `.shop`
costs £2.99 to register and £29.99 to renew; handing that over as a gift and
billing £29.99 a year later is the exact renewal cliff this site's own pricing
page says it does not run. Checking both leaves .co.uk, .uk, .com, .net, .org,
.dev, .app, .biz and .eu.

#### Live setup progress

`provisionOrder()` writes a row per step into `setup_steps` — `pending` →
`running` → `ok`/`failed`/`skipped` — and the wizard polls
`/panel/setup/:id/status` once a second.

**Polling, not server-sent events.** SSE needs `proxy_buffering off` in nginx to
work at all, and a progress bar that silently never moves in production because
of a missing directive is worse than a request a second.

Provisioning is **not awaited by the HTTP request** that starts it. It takes
seconds to a minute; holding the request open would show a blank tab and then
time out behind nginx.

#### Domains on an account

**Anyone with an account can add a domain they already own.** Registering one
through us is a purchase and goes through checkout; naming one you own is not,
and gating it behind a sale would mean a customer moving a live site cannot see
the panel they are being asked to trust. `/panel/domains/add`.

**Adding a domain is a job you can watch.** The form post records the domain
and starts a run (`src/domain-setup.js`); the domain's page opens on a card
listing every step the run will take — the delegation lookup, the zone, the
website, mail, the certificate — and lights them up as they happen, with a
line under each saying what is going on and then what happened, an elapsed
clock, and "Continue in the background". Leaving does not stop it: the Domains
list shows "Setting up…" with the current step over the live channel, and a
notification carries the outcome. When the run ends the card refreshes the
page through the no-reload router so the cards below agree with it. Runs and
steps live in `domain_setup_runs` / `domain_setup_steps`; a run a restart
left open is closed at boot. `../tool/cloud_domain_add_drive.py` (repo root) adds a test
subdomain through the form, photographs the steps, and removes it.

For a subdomain the order is website → A record → certificate: Let's Encrypt
has to reach the name, and a subdomain resolves nowhere until its record is
in the parent's zone. Removing a subdomain takes that record with it (only the
one pointing at us). Hestia reports every Let's Encrypt refusal as exit 15
"could not connect"; the real reason is in `/var/log/hestia/LE-<user>-<domain>.log`
— five certificates for one exact name in a week is their limit, and a test
loop hits it.

**Email-only domains.** A customer who keeps their website elsewhere and wants
only mailboxes here points ONE record at us — the MX, at `MAIL_HOSTNAME` — and
that is the whole proof. `verify()` checks the MX for every domain
(`nameservers.mxPointsAtUs`), writes `mx_verified_at`, and a domain that is
not pointed at us but whose MX is becomes `active` with a mail domain on the
node and nothing else: no zone, no site, no certificate, and never the
four-day clock. It is listed as "Email here", `mayHaveMail` allows mailboxes,
and the Email page shows the SPF/DKIM records to paste at their provider
(`needsRecords`, as for a domain verified by A record). Exchangers that are
not ours are reported — mail is split until they go — never refused.

**Two names for the same two machines.** `ns1/ns2.onzep.uk` are the same
nameservers as `ns1/ns2.vesopa.com`, and a domain delegated to either pair —
or one of each — verifies. Nothing ever prints the `onzep.uk` names: every
instruction, email and "Point it at us" card shows `NS1`/`NS2` only. The
aliases live in `NS_ALIASES`, aligned by position with `NS1`/`NS2`, and an
alias only counts while the public DNS says it resolves to the same address as
our own nameservers (`nameservers.acceptedAliases`) — heat6.com was once falsely
verified because `ns1.onzep.uk` was a *different* box whose zone happened to
name ours, and a list that trusted the name would do it again the day the name
moves.

**It gets them nothing until the nameservers agree.** A domain typed into a form
is a claim, not a fact — the person typing it may not own it, and a platform
that will serve a site, accept mail and issue a certificate for any name it is
handed is a platform for impersonating other people's domains. The delegation is
the proof: `src/nameservers.js` asks the *public* DNS (1.1.1.1 and 8.8.8.8, not
the node's own resolver, which would answer authoritatively for zones it holds
and turn the check into "do we have a zone for this") and every nameserver it
answers with has to be one of ours. One of two is not enough — a domain
delegated half to us and half to somebody else is served by both at random.

| `domains.source` | Where it came from | Can it be dropped? |
| ---------------- | ------------------ | ------------------ |
| `registered` | bought through us at the registry | **Never.** It was paid for and it is theirs. |
| `transfer` | transferred in | **Never**, same reason. |
| `external` | registered elsewhere, added here | Yes, if it never points at us. |

**An external domain has `DOMAIN_NS_GRACE_DAYS` — three — to point at us.** The
deadline is written onto the row when it is added, so the date the customer is
shown is the date that is enforced. Past it, the sweep sets the row `removed`,
logs it and emails them what to do about it; the domain itself is untouched and
adding it again later is allowed. Leaving it in the list forever would mean the
panel shows domains this company does not host.

**The sweep will not run at all unless `NS1` and `NS2` themselves resolve.**
If our own nameservers are not answering, then nobody can point a domain at
them, every check fails for a reason that is entirely ours, and a grace period
enforced on top of that would delete customers' domains as punishment for our
outage. The job logs loudly and does nothing instead.

> This is not a hypothetical guard. When it was written,
> `ns1.vesopaepos.com` and `ns2.vesopaepos.com` had **no DNS records at all** —
> `vesopaepos.com` is delegated to `ns1/ns2.onzep.uk` and the glue for the
> hosting nameservers was never published. Until A records (and, since they are
> inside the domain they serve, glue at the registry) exist for both, domain
> verification cannot succeed for anybody, and the boot log says so on the line
> that starts `[jobs]`.

Verification runs from three places, all the same function: the sweep every
`DOMAIN_RECHECK_MINUTES`, the customer's own **Check now** button, and the SSL
retry — because somebody pressing that button has usually *just* changed their
nameservers, and the stored answer is by definition the one from before they
did. When it passes, `pointAtNode()` creates the zone, the website and the mail
domain and issues the certificate, all tolerating "already exists".

**DNS is editable for any domain we are answering for.** The zone lives on the
node — our nameservers *are* the node — so `/panel/domains/:id/dns` is editing
the file that answers the query, with no copy in our database to drift and no
publish step. It is refused when the domain is delegated elsewhere, because an
editor writing into a zone nobody queries is worse than no editor at all: the
customer would believe the change had been made.

#### SSL

**Three conditions, all checked in the route and all explained on the page:**

1. the hosting is ours — a certificate is installed on a web server, and we can
   only install one on ours;
2. the hosting is **paid and active** — `status = 'active'` is reachable only
   through a settled payment;
3. the domain resolves to us — Let's Encrypt proves control by fetching over the
   domain, so issuing for a name we do not serve is not possible and would be
   certifying somebody else's domain if it were.

#### Email

Business email provisions automatically: a paid order creates the mail domain on
the Hestia node, reusing the customer's existing account if they have one.

**Mailboxes are free with a hosting plan** — how many is `plans.mailboxes`, per
plan, editable in the admin — and a business email plan adds more by the
mailbox. `src/mailboxes.js` adds the two together, counts what is in use **on
the node** rather than from a counter of our own (support can add a mailbox by
hand, and a counter would be wrong in the direction that lets somebody exceed
what they bought), and the create route re-checks the allowance at the moment of
the click rather than trusting the page it was drawn on.

Both sources only count while `active`: a suspended hosting account or a lapsed
mail subscription grants nothing. Marketing plans count for nothing here — they
are contact lists, not inboxes.

**Marketing email is set up by hand and says so on the page.** Bulk sending is
deliberately kept off the web servers — a campaign from a shared node damages
its sending reputation and takes every other customer's ordinary mail with it.
A paid order records the subscription and logs `email.manual_setup_required`.

---

### Mock, test and live

**Both integrations default to mock, and that is deliberate.** The entire site
works end to end without a single credential: you can search a domain, buy a
plan, check out, and provision the order. Nothing is bought and no account is
created.

| Variable       | Values                                                            |
| -------------- | ----------------------------------------------------------------- |
| `DNA_MODE`     | `mock` fake · `test` real API, sandbox registry · `live` real money |
| `HESTIA_MODE`  | `mock` logs the commands · `live` real accounts on the node        |
| `SSLCZ_MODE`   | `mock` a fake gateway page at `/pay/mock/*` · `live` real payments  |
| `PAYMENTS_MODE`| `manual` — the fallback when no gateway is available at all         |

The admin dashboard shows an amber banner whenever either is in mock mode, so
"why did no domain get registered" is answered before it is asked.

#### Searches run against production even in test mode

`DNA_MODE=test` sends **registrations** to the OTE sandbox but **availability
searches to the live gateway**, because the sandbox carries a reduced TLD set:
`.co.uk` and `.uk` return nothing at all from it — not "taken", simply absent.
Pointing the search box there would tell a British customer that the one
extension they came for does not exist.

A lookup is read-only. It registers nothing and costs nothing. Set
`DNA_SEARCH_ENDPOINT=mode` to force searches onto the sandbox too.

#### Going live

1. **Registrar.** `DNA_MODE=live`, restart. Before you do:
   - **Fund the account.** The live balance was $0.00 as of 2026-08-05. Searches
     work perfectly on an empty account and registrations fail *after* the
     customer has paid. The admin Settings page shows the live balance in red
     when it is zero.
   - **Check the rate card.** The registrar bills in **USD**; our prices are in
     GBP. The `cost_pence` figures in `seed.sql` are informed estimates in GBP
     and have not been reconciled against a real invoice.
2. **Hosting node.** Set `HESTIA_HOST` to the Azure box, `HESTIA_ADMIN_PASSWORD`
   to the Hestia admin password, `HESTIA_MODE=live`.
   Create the packages `starter`, `business` and `pro` on the node first — they
   are what actually enforce the plan limits, and `v-add-user` fails without
   them. Add this server's IP to Hestia's API allow list.
3. **Payments.** Set the gateway credentials and take the adapters off mock.
   Everything downstream of a confirmed payment already runs through
   `provisioning.activateOrder(orderId)` — the same function the admin's "Mark
   paid" button and the reconciler call — which is why that logic is a module
   and not inline in a route.
4. **Nameservers.** `NS1` and `NS2` must actually be the hosting node, because
   they are what every domain is checked against. Point them at the box, then
   confirm from somewhere else on the internet that they answer.


### The background jobs

`src/jobs.js`, started from `server.js`, one timer, three duties. All three
exist for the same reason: something outside this process changes state and
never tells us.

| Job | What it does |
| --- | ------------ |
| `reconcilePayments()` | asks each gateway what became of every pending attempt; closes the ones whose session has died |
| `finishPaidOrders()` | builds the account for any order that is paid but has no `activated_at` |
| `sweepDomains()` | checks delegations, serves what now points here, drops external domains past their grace period |

```
JOB_INTERVAL_MINUTES     5     how often a pass runs. 0 turns the timers off
JOB_BATCH                25    rows one job will touch in a pass
PAYMENT_SESSION_MINUTES  90    how long an attempt is worth asking about
PAYMENT_RECHECK_MINUTES  5     floor between two questions about the same attempt
DOMAIN_NS_GRACE_DAYS     3     how long an external domain has to point at us
DOMAIN_RECHECK_MINUTES   15    floor between two lookups of the same domain
DOMAIN_PROBE_DAYS        45    stop probing a domain that has never pointed here
DNS_RESOLVERS            1.1.1.1,8.8.8.8
```

**A timer, not cron.** Every job needs the same pool, adapters and provisioning
code as the web routes; a crontab entry would be a second copy of the boot
sequence maintained by hand. **If this ever runs on more than one node**, set
`JOB_INTERVAL_MINUTES=0` on all but one of them — the jobs are safe to run twice
(every write is guarded) but there is nothing to be gained by it.

Every job swallows its own errors and every one is batched: a sweep that throws
must not take the web server down, and a weekend's backlog must not open four
hundred sockets at once. The pass logs **only when something happened** — a line
every five minutes saying "nothing to do" is a log nobody reads, and this is a
log that has to be read on the day a payment goes missing.

`views/partials/header.ejs` defines the nav ONCE and renders it twice — as the
desktop bar and as the full-screen sheet. `hero-net.ejs` is the animated network
behind the hero.

`views/partials/cart-main.ejs` and `cart-summary.ejs` are the basket's two
columns. They are partials rather than part of the page because the server
re-renders them on their own after every basket change and hands them back as
fragments — see below.

### The header

**Nav labels never wrap.** `white-space: nowrap` on `.nav-link`, which means the
only two outcomes left are "fits" and "pushes the document sideways" — there is
no graceful middle any more, by design. So the breakpoint is **measured**: the
row is brand 235 + links 485 + actions 260 + gutters 88 = 1068px in CAD, and
"CA$" being wider than "£" is what makes Canadian dollars set it. It collapses
to the sheet at 1140px, which is deliberately about seventy pixels of headroom
rather than the tightest number that fits.

**On the homepage the bar sits over the hero.** `navOver` makes it transparent
with light text, and it fades to the ordinary white bar once the hero has
scrolled past — one `.is-stuck` class and one scroll listener, so the two states
cannot disagree about the threshold. Both wordmarks ship and CSS picks between
them; swapping the `src` in JavaScript would show a black logo on black for the
first frame.

**Below 1140px it is a full-screen sheet**, not a dropdown. The dropdown had to
scroll inside itself on a short phone and covered only part of the page behind
it. The sheet has room for a line of description per link and puts the account
buttons where a thumb reaches; on a tablet it uses two columns. It traps focus,
closes on Escape, and **pins the scroll position** rather than only hiding
overflow — on iOS the page behind still scrolls under an `overflow: hidden`
body, so closing the menu would drop you somewhere else on the page.

### The hero

Full viewport (`100svh`, not `100vh` — `vh` counts the mobile URL bar as though
it were not there, which pushes the search box below the fold on the one device
where that matters most).

Behind it is an **inline SVG network**: sites linked in a mesh, data packets
travelling the links, status pings, two server racks with activity lights that
blink out of step, and a slowly turning globe. It is masked out of the middle,
because it sits behind a headline that has to stay readable.

Inline SVG rather than an image or a canvas: an image cannot animate and would
be a second download before first paint; a canvas would need a rAF loop running
for as long as the page is open and draws nothing until JavaScript has parsed.
The SVG paints with the document, costs no request, and keeps running with
scripting blocked. **Every animation is transform or opacity only**, so nothing
here can force a layout.

Micro-interactions, all of which degrade to nothing:

| Input | What happens |
| ----- | ------------ |
| Mouse | Auroras, mesh and a spotlight move at three different depths — one rAF per frame at most, never per event |
| Touch | A ring from where the finger landed (there is no hover on a phone, so the spotlight never fires there) |
| Scroll | The mesh drifts up more slowly than the page, capped at one viewport |
| Idle | The placeholder types real example domains, and stops for good the moment the field is focused |

### Three. Two. Online.

The claim everywhere else is "online in minutes". This section is where it stops
being a sentence: a countdown, the three things that actually happen with the
real elapsed time against each, and a browser window that goes from a spinner to
a padlock and a live page.

Steps on the left, window on the right, so cause and effect are beside each
other and the whole thing lands in **885px — one screen**. Stacked it ran to
nearly two, and the countdown had scrolled away before the window finished
animating, so the two halves never appeared together.

It runs **once**, when scrolled into view, then holds its finished state. A loop
turns a demonstration into wallpaper, and something moving in the corner of the
eye while somebody reads the price above it is a cost with no benefit.

Everything it says is in the markup already; the JavaScript only reveals it in
order. Under `prefers-reduced-motion` it shows the finished article immediately
— the information is the three steps and their timings, and none of it lives in
the animation. The network stays drawn but stops moving: the request is about
motion, not about wanting a blank page.


### One way in

**The Vesopa account is the only sign-in.** `/login` is one button — *(mark)
Continue with Vesopa* — and nothing else: no email field, no password, no
"Forgotten?", no "Create an account". The first Vesopa sign-in from an address
the panel has never seen creates the customer (`src/routes/vesopa-sso.js`),
which is exactly what `/register` used to create minus the password. Checkout
asks a stranger to continue with Vesopa before it takes their billing details;
the basket is a cookie and survives the round trip. Staff sign in to `/admin`
the same way, matched against `hosting_admins` by verified address and never
created.

For that to work, the `vesopa-cloud` client on auth.vesopa.com has
`allow_self_enroll = 1` (its `schema_020`). With it at 0, everybody who is not
already on that client's member list is turned away on auth.vesopa.com with
"not been given access to Vesopa Cloud" — which is what the owner met, as a
stranger to his own product's list.

`VESOPA_AUTH_PANEL_ONLY=off` brings every password form back exactly as it was:
the routes are still there behind the flag (`config.VESOPA_ONLY`), so rolling
back is a restart, not a deploy.

**A refusal is a redirect, never a render.** The Vesopa callback used to render
the sign-in page ON the callback address when something went wrong. That
address carries a one-time code, so a reload replayed it with a dead code, and
Safari — which had the old password form in its history — asked "Confirm form
resubmission". Every failure now sets a flash and redirects to `/login`, which
draws the message inline and where a reload does nothing.

**The browser's own loading state never shows.** `public/assets/js/loadbar.js`
draws the same green line auth.vesopa.com draws, started by an inline script in
the `<head>` before first paint (admitted by a per-request CSP nonce), and
`nav.js` fetches links and posts forms itself so the browser has nothing to
spin for. A route that redirects answers a router request with `204` and
`X-Vesopa-Location` (see `src/server.js`). `app.js` and `panel.js` run once per
document and re-decorate each page on `vesopa:navigated`, with their
document-level listeners bound to a per-page AbortSignal. Pages whose script
holds state a swap would strand — the file manager, the terminal, the app-job
pages, onboarding — carry `data-native-nav` on `<body>` and are always reached
and left by a real navigation, bar included.

### Two languages

The site is published in English and Bangla. Bangla has addresses of its own —
`/bn/hosting`, `/bn/domains/tld/com` — because a search engine never sends a
cookie, and a language that lived only in a cookie is a language Google never
sees. The panel, the basket, sign-in and the payment returns have one address
each and follow the remembered choice instead; none of them is ever indexed.

**The English text is the key.** Every string is written in the template as it
reads in English and wrapped — `<%= t('Web hosting') %>` — and the Bangla lives
in `src/i18n/bn/*.json` under that same English. It is the gettext arrangement,
chosen over `t('nav.hosting')` for one reason: this codebase is read and edited
in English, and a template full of dotted keys is a template nobody can review
without a second file open. Whitespace is collapsed before lookup, so a
paragraph may stay wrapped across lines in the source.

    t()     plain text, printed with <%= %>
    th()    a string that carries its own markup, printed with <%- %>
    tn()    one and many
    req.t() the same thing in a route, where the request knows the language
    VT.t()  the same thing in a browser script (public/assets/js/i18n.js)

A string with no Bangla falls back to its English, so a half-finished catalogue
is never a broken page — which is exactly why it needs a check that fails:

```bash
npm run i18n:extract              # find new strings, merge them in
npm run i18n:extract -- --prune   # and delete keys the source no longer has
npm run i18n:check                # exit 1 until it is finished and sound
```

`i18n:check` fails on four things, in the order they cost a customer something:
a string with no translation; a `{placeholder}` that does not match its English
(a dropped one prints a sentence with a hole in it, an invented one prints a
literal `{days}`); a `<tag>` that does not match (these are printed with `<%- %>`,
so an unbalanced tag breaks the page around it); and one English string with two
different translations in two files, where the loader picks whichever sorts last.

**A fifth test exists because of a bug that passed the other four.**
`clientMessages` serves only `client.json`, but the extractor leaves a key in
whichever file it is already in — so a string that was server-side first and
later became a `VT.t()` call stays in `panel.json`, is translated, passes every
other check, and is still English in the browser. "Add it" did exactly that.
**NOT SERVED** catches it now.

**Adding a third language is a row in `LOCALES` and a folder of JSON.** That row
carries the language's numerals, the stylesheet only its pages load, the fonts
to preload, whether it abbreviates a month and its text direction — and
`head.ejs`, `currency.js`, the browser's `i18n.js`, the switcher, the sitemap
and both scripts all read from it. There is no `if (locale === 'bn')` anywhere.

**Bangla is written with Bangla numerals**, grouped the Bangla way — ২,০০,০০০,
not 200,000 — and `currency.format()` does it for whichever currency the visitor
is being shown, because the grouping is the part that genuinely varies while the
symbol is our own column's. `.mono` is the deliberate exception: a DNS record, a
connection string or a disk figure keeps Latin digits, because it is about to be
copied into a terminal.

`public/assets/css/bn.css` loads on Bangla pages and nowhere else. It carries a
self-hosted Noto Sans Bengali — one fewer third party in front of a customer,
and nobody new for the privacy page to name — with a `unicode-range` so that an
English word inside a Bangla sentence still renders in the Latin stack. The rest
of it is room: Bengali hangs its vowel signs above and below a headline stroke,
so the line-heights the English design sets tight would clip them, and every
`text-transform: uppercase` is dropped because Bengali has no case and the rule
only mangles the English words sitting inside the same label.

**The switch is a full page load, on purpose.** `nav.js` swaps `body.innerHTML`
and leaves `<head>` and `<html lang>` alone, so a language changed through the
router would keep the old `lang` attribute, never load the Bengali font, and go
on showing the old language's strings in anything a script writes. The switcher
links carry `data-no-router`. A language change is rare and a full load is
instant on a warm cache; correctness wins.

**Search engines.** Every public page carries reciprocal `hreflang` in its head
and again in `sitemap.xml`, where each page is listed once per language with the
same alternates block and an `x-default` pointing at the English. Google ignores
a one-sided pair and judges the two as duplicate sites, so both halves matter.
`robots.txt` disallows `/lang/` and `/currency/`: both are redirects that set a
cookie and send the crawler back where it came from, so following them indexes
nothing and multiplies every page by the number of languages and currencies.
Titles and meta descriptions are translated too, including the ones that quote a
live price — those interpolate `{price}` rather than concatenating, because
Bengali does not put the figure where English does.

**What is deliberately English.** The terms, privacy, acceptable-use and refund
documents are published in English in every language, with a translated notice
at the top saying so. A contract translated into a second language is a second
contract, and the day a liability or refund clause reads differently in the two
it is the customer and us arguing about which one they agreed to. Everything
around the document — the page, the navigation, the notice — is translated, and
so are the four document names; `legal.js` keeps a module-level `const t = (s) =>
s` whose only job is to make those names visible to the extractor, because
`req.t(doc.title)` builds its key from a variable and a scanner cannot see it.

The transactional emails are English too, for now. Sending one in the customer's
language needs the language stored against the customer; `withLocale()` in
`src/i18n` is the half that is already written.

### Decisions worth knowing

**Money is integer pence, everywhere.** A float pound value rounds wrong on the
third multi-year order and nobody notices until a reconcile.

**The registrar rejects concurrent requests with 429.** Two bulk searches issued
at the same instant, one succeeds and one fails. Chunks therefore run
sequentially, never `Promise.all`. An earlier version fanned them out and
roughly half of every search came back "could not check" for no visible reason.

**The search box asks two questions, not one.** `/api/domains/check` looks up
only the exact name the visitor typed and answers in about a second;
`/api/domains/suggestions` fetches the alternatives afterwards. One combined
call took four seconds before anything could be shown, and six sevenths of that
wait was for a cross-sell nobody asked for.

**A grid or flex child needs `min-width: 0`.** It defaults to `min-width: auto`
and refuses to shrink below its content, so one `white-space: pre` block or one
unwrapped table widens its column, its grid, and then the whole document —
every section on the page scrolls sideways, not just the one at fault. There
are rules for this in both `app.css` and `panel.css`; do not remove them.

**Never set `grid-template-columns` in an inline `style`.** An inline style
beats every stylesheet rule, so no media query can collapse it. Both the contact
and checkout pages did this and stayed two-column on a 360px phone.

**Prices live in the database, not in code.** Unlike the EPOS subscription
plans, nothing external is created from a hosting price, so an admin editing one
cannot desynchronise anything already sold. Edits are live on the site
immediately — `pricing.invalidate()` runs on every admin write.

**The registrar's price is never quoted to a customer.** Availability comes from
the API; the price always comes from our `tlds` table. A registrar changing its
rate card mid-session must not change what someone is charged halfway through a
checkout.

**The basket is a cookie holding references only** — a plan slug, a domain, a
term. Every price is looked up again server-side at checkout, because anything
else lets a customer with a text editor set their own price.

**Every VARCHAR pins `COLLATE utf8mb4_general_ci`.** On the live MariaDB a bare
`utf8mb4` resolves to `uca1400_ai_ci`, which does not compare against
`general_ci` — an email column left bare joins fine on a dev machine and
silently matches nothing in production. `schema.sql` ends with a repair pass
that fixes any column that has drifted.

**Sessions are stateless signed cookies** carrying a fingerprint of the password
hash. Changing a password changes the fingerprint, which invalidates every
cookie already issued — that is how "sign out everywhere" works without a
session table.

**Expiry never suspends anything by itself.** Same rule as the EPOS
subscriptions: a lapsed date raises a flag and sends an email. Suspension is a
deliberate act by a human.

**Provisioning is idempotent and tolerates partial failure.** If the account is
created and SSL then fails because DNS has not propagated, the customer keeps a
working account and gets a clear message. Rolling back a live account over a
certificate that will succeed in an hour would be worse for everyone.

### Applications

`/panel/apps` installs software onto a customer's site, `/panel/apps/node`
manages the Node processes, and `/panel/apps/runtime` picks the language version
and its settings. Three pieces:

| Piece | Where | What it is |
|---|---|---|
| Catalogue | `src/app-catalogue.js` | Names, blurbs, logos, what each app needs. No executable content. |
| Recipes | `apps/broker.py` | The commands, keyed by the same slug, running as the customer. |
| Panel | `src/routes/panel-apps.js` | Sends a slug and validated arguments, never a command. |

The two slug lists are a contract; `npm run check:apps` fails the build if they
drift, because a card with no recipe is a button that 500s.

**"Working" is a claim we only make when it is true.** pm2 reports `online` for
a process that exists — including one that is crash-looping, that never bound
its port, or that throws on every request. A panel repeating that word next to a
green dot tells a customer their broken site is fine, they believe it, and the
ticket arrives two days later. So `health()` in `src/apps.js` combines three
facts that are allowed to disagree — the pm2 status, the restart count read
against uptime, and a real HTTP probe of the app's port — and the pessimistic
one wins. That is the whole reason the Node pages exist.

**Nothing an install touches is deleted.** Every recipe assembles under
`~/.vesopa/build/<id>` and is moved into place only on success, and whatever was
in the web root goes to `~/.vesopa/replaced/<name>-<timestamp>`. A failed install
leaves the site exactly as it was.

**The mock is the same shape as the real thing.** With no broker socket the
whole feature is clickable on invented data, which is how the pages were built.
Two bugs have already come out of the mock diverging from the live answer — a
version list with no extensions, and a job with no `finished` flag that polled
for ever — so the two go through the same shaping code now. On a server this
must be `APPS_MODE=live`: the automatic fallback would report a dead site as
Working, and `npm run preflight` fails if it is not set.

### Not built yet

Moved to *What's left* above, checked against the code on 2026-12-08.

### Known registrar limitations

Measured against the account on 2026-08-05, not assumed:

- **Live balance is $0.00.** Nothing can be registered until it is funded.
- **OTE cannot register anything.** A correctly-validated `.com` registration
  returns `Dna.DomainService:Epp:10001 — An error occurred in the EPP
  integration`, and `.co.uk` is not carried by the sandbox at all. The request
  payload is correct (it passes validation); this is theirs to fix. Worth raising
  with DomainNameAPI support before relying on the sandbox for a dress rehearsal.
- **`phoneCountryCode` must be bare digits** — `44`, never `+44`. Sending the
  plus fails the whole registration with a generic "Validation failed"; the
  field name is only in the `validationErrors` array, which `call()` now unpacks
  into the error message.
