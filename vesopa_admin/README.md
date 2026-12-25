# admin.vesopa.com (vesopa_admin)

admin.vesopa.com is Vesopa's own staff console. The owner (`OWNER_EMAIL`) and
the admins the owner adds use it to run every venue, licence and Vesopa app
from one place: the live overview, venues and their licences, Fleet (device
health, versions, errors, batch up/downgrade), our Windows installers
(Downloads, Versions), terminals and access keys, card providers, virtual
printers, subscriptions, Cloud hosting, the audit log, the server page and
Vesopa AI for the owner. Venues and their staff never use it. It is a Node.js
(Express 5, EJS) app that runs on the Cloud box under Hestia user
`vesopasoftware`, pm2 name `admin.vesopa.com`, listening on 127.0.0.1 port
5095 (`ADMIN_PORT`) behind the domain's HTTPS proxy. Version **1.0.0**
([package.json](package.json)); the app does not bump this number per release.

## How it fits with the other Vesopa apps

- It owns almost no data. Venues, licences, modules, devices, terminals and
  printers live in the back office (`vesopa_server`,
  backoffice.vesopaepos.com). admin.vesopa.com reads and changes them through
  the back office's `/api/admin/*` routes, with a service key. Gift, Cloud
  hosting and vesopaepos.com subscriptions work the same way.
- Its own MySQL/MariaDB database is `vesopa_admindb` (`DB_NAME`): admins,
  sessions, audit log, scheduled jobs, installer list and a few settings
  (see [schema/schema.sql](schema/schema.sql)).
- Sign-in is "Connect with Vesopa": OIDC against Vesopa Auth
  (auth.vesopa.com). Auth proves who the person is; the `adm_admins` table and
  [src/roles.js](src/roles.js) decide what they may do here.
- What calls it: admins' browsers; tills, kitchen screens, displays and
  kiosks fetch installer files from `/dl/...` (the back office hands them the
  signed address when a venue is pinned to a version);
  `tool/publish_installers.py` registers new installers on the box with
  [scripts/add-release.js](scripts/add-release.js).
- Every upstream call carries the signed-in admin's email in the
  `X-Vesopa-Admin` header, so the other app can record who acted.

## APIs and connections

Public base URL: `https://admin.vesopa.com` (`BASE_URL`). Local port 5095
(`ADMIN_PORT`, never `PORT`: pm2's daemon carries Auth's `PORT=20003`). All
routes are in [src/routes.js](src/routes.js). Forms are HTML `POST`s with a
CSRF token; most pages need a sign-in and a permission from
[src/roles.js](src/roles.js).

### Routes this app serves

**Sign-in and health (no sign-in needed)**

| Method | Path | What |
| --- | --- | --- |
| GET | `/signin` | Sign-in page |
| GET | `/start` | Starts the OIDC sign-in at auth.vesopa.com (`?switch=1` shows the account picker) |
| GET | `/callback` | OIDC redirect URI; checks state, then the `adm_admins` row |
| POST | `/signout` | Signs out (`switch=1` goes straight to `/start?switch=1`) |
| GET | `/healthz` | `{ ok, epos, gift, hosting }`: which upstream keys are set |

**Browser pages (signed-in admins)**

| Area | Paths | Permission |
| --- | --- | --- |
| Overview | `GET /` | `licences.view` (a Vesopa-AI-only admin is sent to `/ai`) |
| Venues and licences | `GET /venues` (`?show=` in-use, not-active, paused, owing, offline, all, not-activated; `&only=` paused or owing narrows not-activated; `?q=` looks in every venue), `GET /venues/:id`, `POST /venues/:id/star` (keep it at the top, for this admin), `POST /venues/:id/items/:item` (add, seats, pause, resume, remove), `POST /venues/bulk` | `licences.view`, actions checked in [src/licences.js](src/licences.js) |
| Terminals | `GET/POST /venues/:id/terminals`, `POST /venues/:id/terminals/:tid/act` (key, unbind, revoke), `.../:tid/provider`, `GET /venues/:id/terminals/:tid`, `POST .../:tid/copy`, `POST /venues/:id/go-mode` | view `licences.view`, change `licences.sell` |
| Card payments | `GET/POST /venues/:id/cards` (tills, online, tap) | view `licences.view`, change `licences.sell` |
| Virtual printers | `GET/POST /venues/:id/print-drives`, `POST .../:drive/phones`, `/test`, `/update`, `/link`, `/remove` | view `licences.view`, change `licences.sell` |
| Catalogue | `GET /catalogue`, `POST /catalogue/:key` (price, on/off) | `licences.view` / `licences.sell` |
| Cloud hosting | `GET /hosting`, `POST /hosting/:id` (suspend, restore) | `licences.view` / `licences.run` |
| Subscriptions | `GET /subscriptions`, `GET /subscriptions/:id`, `POST /subscriptions/:id/:action` (retry, card_link, extend_trial, link_venue, note, change_plan, refund, cancel, reactivate) | `licences.view`; `licences.run` or `licences.sell` per action |
| Fleet | `GET /fleet`, `GET /fleet/:id`, `GET /fleet/:id/logs` (`?format=csv`), `POST /fleet/self-updates` | `versions.manage` |
| Readers | `GET /readers`, `GET /readers/:id`, `POST /readers/:id/register` (once per device), `/settings`, `/update` (over the Wi-Fi), `/jobs` (read a card), `/write` (a member's card, or wipe one), `POST /readers/policy` (the version readers run, and the working hours), `POST /readers/update-all`, `POST /readers/firmware` (a signed release) ([src/reader_pages.js](src/reader_pages.js)) | `versions.manage` |
| Versions | `GET /versions`, `POST /versions` (per venue, ticked, all shown; ask, now, at a time, force), `POST /versions/default`, `POST /versions/updates` | `versions.manage` |
| Downloads | `GET /downloads`, `GET /downloads/:id` (file), `POST /downloads/store`, `POST /downloads/:id` (store-on, store-off, withdraw, restore) | `releases.download`; changes `versions.manage` |
| Server | `GET /server`, `GET /server/live` (JSON, polled by [public/server.js](public/server.js)), `POST /server/alerts` | `versions.manage` |
| Vesopa AI | `GET /ai` | `insights.view` (owner, and the "Vesopa AI" role) |
| Audit | `GET /audit` | `audit.view` |
| Admins | `GET /admins`, `POST /admins`, `POST /admins/:id` | `admins.manage` |

**JSON for the page's own script (signed in, same origin)**

| Method | Path | What |
| --- | --- | --- |
| GET | `/venues/find` | What the "Find a venue" box looks through: id, name, email and group of every venue, starred first (`licences.view` in `epos`) |
| GET | `/ai/api/briefing` | Vesopa AI briefing, from the back office |
| POST | `/ai/api/ask` | A question (CSRF token, 16 kB limit) |
| GET | `/ai/api/records?source=&period=` | The rows behind an answer |
| GET | `/server/live?minutes=` | Live server figures |

**Device calls (no sign-in)**

| Method | Path | What |
| --- | --- | --- |
| GET | `/dl/:id/:sig/:file` | Installer download for a device told to update. `sig` is an HMAC of the release with `RELEASES_SECRET` ([src/releases.js](src/releases.js)) |

There are no webhooks. Static files come from [public/](public/).

### Servers and services it connects to

All upstream calls go through [src/upstream.js](src/upstream.js) (node:http,
not fetch, because fetch refuses port 5060). Each sends
`Authorization: Bearer <key>`; a key shorter than 32 characters counts as not
connected.

| Service | Host (as called) | Direction | Auth | Code |
| --- | --- | --- | --- | --- |
| Back office (`vesopa_server`, backoffice.vesopaepos.com) | `EPOS_API`, default `http://127.0.0.1:5060`, paths `/api/admin/*` (overview, licences, offices/:id/..., modules, app-versions, fleet, fleet/logs, venue-self-updates, terminals, go-modes, payment-providers, print-drives, insights/*) | admin calls back office | `EPOS_SERVICE_KEY` = back office `ADMIN_SERVICE_KEY` (checked in `vesopa_server/src/auth.js`) | [src/apps/epos.js](src/apps/epos.js), [src/licences.js](src/licences.js) |
| Vesopa Gift (`vesopa_gift`, gift.vesopaepos.com) | `GIFT_API`, default `http://127.0.0.1:5070`, `/api/admin/venues`, `.../enable`, `.../disable` | admin calls Gift | `GIFT_SERVICE_KEY` = Gift `ADMIN_SERVICE_KEY` | [src/apps/gift.js](src/apps/gift.js), [src/scheduler.js](src/scheduler.js) |
| Vesopa Cloud hosting (`vesopa_hosting`, cloud.vesopa.com) | `HOSTING_API`, default `http://127.0.0.1:5075`, `/api/admin/services`, `.../suspend`, `.../unsuspend` | admin calls hosting | `HOSTING_SERVICE_KEY` = hosting `ADMIN_SERVICE_KEY` | [src/apps/hosting.js](src/apps/hosting.js) |
| vesopaepos.com subscriptions (`vesopa_web`) | `WEB_API`, default `http://127.0.0.1:5065`, `/api/subs`, `/api/subs/:id`, `/api/subs/plans`, `/api/subs/:id/:action` | admin calls web | `SUBS_SERVICE_KEY` (same name in `vesopa_web/src/routes/subscriptions.js`) | [src/apps/web.js](src/apps/web.js) |
| Vesopa Auth (auth.vesopa.com) | `VESOPA_AUTH_ISSUER`: `/oauth/authorize` (browser redirect), `/oauth/token`, `/jwks.json` | browser goes to Auth; admin calls token and JWKS | `VESOPA_AUTH_CLIENT_ID`, `VESOPA_AUTH_CLIENT_SECRET`; PKCE, state, nonce; client row from `vesopa_auth/schema/schema_027_admin_console_client.sql` | [src/oidc.js](src/oidc.js), [src/session.js](src/session.js) |
| MySQL/MariaDB `vesopa_admindb` | `DB_HOST`:`DB_PORT` (127.0.0.1:3306) | admin calls DB | `DB_USER`, `DB_PASSWORD` | [src/db.js](src/db.js) |
| Mail relay (box's Exim, relays through SMTP2GO) | `SMTP_HOST`:`SMTP_PORT` (127.0.0.1:25) | admin sends | `SMTP_USER`, `SMTP_PASSWORD` (may be empty); From `MAIL_FROM` | [src/mail.js](src/mail.js): venue change emails, owner's daily summary at 08:00 London |
| Google Cloud metadata | `http://metadata.google.internal/...external-ip` | admin calls | none (VM metadata) | [src/server_stats.js](src/server_stats.js), Server page address |
| pm2 on the box | `pm2 jlist` (local command) | admin runs it | runs as the app user | [src/server_stats.js](src/server_stats.js), Server page processes |
| Installer files | `RELEASES_DIR` (default `../../releases`, outside the app folder) | local files | signed links with `RELEASES_SECRET` | [src/releases.js](src/releases.js) |
| Deploy and publish tools | the Cloud box over SSH, as root | PC or GitHub runner calls box | `VESOPA_SSH_PASSWORD` (GitHub secret) or the PC's server login | `tool/deploy_admin_files.py`, `tool/publish_installers.py`, `tool/deploy_memberships.py` |

The back office routes Vesopa AI uses are in `vesopa_server/src/owner_ai.js`
(`/api/admin/insights/briefing`, `/ask`, `/records`). Content-Security-Policy
allows forms to go only to this site and https://auth.vesopa.com
([src/server.js](src/server.js)).

## Structure

```
vesopa_admin/
  package.json          name, version, scripts, dependencies (Node >= 20)
  package-lock.json     locked dependency versions
  .env.example          the settings the box's .env needs (never commit .env)
  node_modules/         generated by npm ci / npm install; not in git
  src/
    server.js           builds the Express app: security headers, static files, router; starts the scheduler and server stats
    config.js           reads every setting from the environment once
    routes.js           every route and page (sign-in, overview, venues, fleet, versions, downloads, AI, admins ...)
    roles.js            roles, per-app limits and permissions (owner, support, billing, Vesopa AI ...)
    session.js          session cookie, adm_sessions rows, CSRF check
    oidc.js             Connect with Vesopa client (PKCE, state, nonce, JWT checks)
    db.js               mysql2 pool and small query helpers
    audit.js            writes and reads adm_audit
    catalogue.js        the licence lines a venue can have and how each is paused
    venue_groups.js     which venues are activated, in use, not active or not activated: the one place that decides
    venue_stars.js      the venues an admin keeps at the top (adm_venue_stars, makes itself)
    licences.js         overview and venue data; add, seats, pause, resume, remove across apps
    releases.js         our Windows installers: list, files, signed device links, Store flags
    scheduler.js        once a minute: finish grace-day jobs (Gift), owner's daily summary, subscription pauses
    server_stats.js     CPU, memory, disk, network, pm2 processes, alert levels (adm_settings)
    mail.js             nodemailer through the box's relay
    upstream.js         one HTTP call to an upstream app with its service key
    apps/
      epos.js           back office /api/admin/* calls
      gift.js           Gift admin API calls
      hosting.js        Cloud hosting admin API calls
      web.js            vesopaepos.com /api/subs calls
  views/                EJS pages: _top/_bottom layout, overview, venues, venue, terminals, terminal_settings,
                        venue_cards, print_drives, catalogue, hosting, subscriptions, subscription, fleet,
                        fleet_venue, fleet_logs, versions, downloads, server, ai, audit, admins, signin, noaccess
  public/
    admin.css, admin.js the console's style and its small page script (toggles, confirms, tick-all)
    ai.css, ai.js       the Vesopa AI page (briefing, ask, overviews)
    server.js           browser script for the Server page charts (not the app server)
    brand/, icons, og.png, manifest.webmanifest   the official wordmark and V, copied from vesopa_auth/public/brand
                        (its BRAND.md has the rules; test/venues.test.js checks they are the same files), and link preview
  schema/
    schema.sql          vesopa_admindb tables: adm_admins, adm_sessions, adm_audit, adm_scheduled,
                        adm_state, adm_releases (safe to re-run; adm_settings creates itself)
  scripts/
    add-release.js      registers an installer copied to the box (run by tool/publish_installers.py)
    remote-install.sh   first install / full deploy on the box: domain, certificate, database, keys, pm2
  test/
    admin.test.js       end to end against a real MariaDB and fake back office and Gift (skips with no DB)
    venues.test.js      activated and not activated venues: the rule, the pages, the star, the search (skips with no DB)
    server-stats.test.js  unit tests for the Server page figures
```

### Activated and not activated venues

Owner, 2026-12-25. A venue is **activated** once a device has signed in or a
sale has been made; otherwise it is **not activated** (mostly free trials that
never started) and has its own area on Venues, Fleet and Versions. Of the
activated, **in use** means a device was heard from or a sale was made in the
last 15 x 24 hours, and **not active** means neither. These are only words on
the screen: nothing is paused, removed or stopped by them. The facts come from
the back office's `/api/admin/overview` (`device_ever`, `sale_ever`,
`last_used_at`, `recent`, `created_at`, `paying`, `paid_ever`, `trial`,
`recent_days`); while it does not send them, every page is as it was before.

## Build, run, test, deploy

Local:

```
cd vesopa_admin
npm ci
cp .env.example .env      # then fill it in
npm run dev               # node --watch src/server.js
npm start                 # node src/server.js
npm test                  # node --test test/*.test.js
```

`test/admin.test.js` needs a local MariaDB at 127.0.0.1 as root with no
password (it creates `vesopa_admin_selftest`); without one it skips. There is
no build step.

Deploy (from the repo root):

- **Code change:** GitHub Actions workflow
  [admin.vesopa.com - code](../.github/workflows/admin-code.yml) (Run
  workflow, type `deploy`), or `python tool/deploy_admin_files.py` from the
  PC. It backs up, uploads `src`, `views` and `public` only, runs
  `node --check`, restarts pm2 `admin.vesopa.com` and asks `/healthz`. It
  leaves `.env`, `node_modules`, `package.json`, `scripts`, `schema` and the
  database alone.
- **Full install or dependency/schema change:**
  `python tool/deploy_memberships.py --admin` bundles the app (no
  `node_modules`, no `.env`), Gift's and Hosting's admin API files and Auth's
  `schema_027_admin_console_client.sql`, uploads them and runs
  [scripts/remote-install.sh](scripts/remote-install.sh) on the box
  (`--check` says what it would do). It makes the service keys once and never
  prints them.
- **Installers:** `tool/build-installers.ps1` builds (and normally signs) the
  Windows installers; `python tool/publish_installers.py` copies one to the
  box and runs `scripts/add-release.js`, so it shows on Downloads. It refuses
  unsigned files unless `--allow-unsigned` is given. The till release
  workflow (`.github/workflows/windows-till-release.yml`) does the same from
  GitHub. See [RELEASING.md](../RELEASING.md).
- Live path on the box: `/home/vesopasoftware/web/admin.vesopa.com/private/nodeapp`,
  backups in `/home/vesopasoftware/backups/admin/`.

## Status

Dates are commit dates on main unless marked "per notes".

- 2026-10-05: Stage 1 live: sign-in, admins and roles, venues and licences,
  catalogue, hosting, audit, owner's daily summary (commit df64b07b).
- 2026-10-05 to 2026-10-20: Downloads and per-venue Versions; Store copies
  follow the pins; install now / at a set time / force.
- 2026-10-24: Subscriptions page live (subscriptions then in sandbox, per
  docs/plans/2026-10-24-cashback-subscriptions-hardware.md).
- 2026-11-03: Fleet (device health, versions, errors, logs and CSV, batch
  up/downgrade, venue self-update rights). Live per notes of 2026-11-03.
- 2026-11-05: Terminals and access keys, Copy to terminal, Card payments per
  venue and per device, Go modes, Server page. Live per notes of 2026-11-05.
- 2026-11-06: Virtual printers page.
- 2026-11-23: Vesopa AI merged (#73). **Built, not deployed.**
- 2026-11-24: npm dependency bump (#91), package-lock only.
- Installers on Downloads have been unsigned since till 1.16.56
  (2026-11-20); the latest per docs/OWNER-REQUESTS.md is till 1.16.63
  (2026-12-04).

Known drift:

- Main holds Vesopa AI (`/ai`, `/ai/api/*`, views/ai.ejs, public/ai.*), so
  any run of "admin.vesopa.com - code" now also puts `/ai` live. It needs the
  back office's `/api/admin/insights/*` live first (Go - server live).
- The code deploy does not ship `package.json`, `package-lock.json`,
  `scripts/` or `schema/`. The 2026-11-24 dependency bump is on the box only
  if a full install ran after it (not checked).
- [.env.example](.env.example) lacks `WEB_API`, `SUBS_SERVICE_KEY`,
  `RELEASES_DIR` and `RELEASES_SECRET`, which [src/config.js](src/config.js)
  reads.
- [src/apps/web.js](src/apps/web.js) and the routes still say subscriptions
  are billed through Dojo; the owner moved them to Stripe on 2026-12-01
  (docs/OWNER-REQUESTS.md). Whether `/api/subs` changed was not checked.
- `src/server.js` points at a plan in `/mnt/project-files/plans/`, which is
  not in this repo.
- The live box was not checked for this README.

## What's left

- [ ] **Vesopa AI for the owner** (admin.vesopa.com/ai): built and merged,
  not deployed. Waits on the owner's go-ahead. To go live: Go - server live
  (back office `owner_ai.js`), then admin.vesopa.com - code (type `deploy`).
  Source: [docs/OWNER-REQUESTS.md](../docs/OWNER-REQUESTS.md), Vesopa AI
  section, 2026-11-21.
- [ ] **Signed installers again.** Code signing and the Store API upload fail
  since the Entra app "Vesopa" became Microsoft-Account-only (AADSTS9002346),
  so every installer on admin Downloads is unsigned. Waits on the owner in
  Microsoft Entra (Supported account types back to the organisation's
  directory, or a separate signing/Store app). Source: docs/OWNER-REQUESTS.md,
  2026-11-30 and 2026-12-03 rows; memory note entra-vesopa-app-msa-only,
  2026-11-30.
- [ ] **Store submission secret** (`MS_STORE_CLIENT_ID` /
  `MS_STORE_CLIENT_SECRET` in GitHub) so Store releases can be marked live on
  Downloads again. Waits on the owner. Source: docs/OWNER-REQUESTS.md,
  2026-11-20 row (1.16.56).
- [ ] **Pontardawe self-update right** in Fleet: not given. Waits on the
  owner. Source: docs/TASKS-2026-11-05.md, 2026-11-05; memory note
  admin-fleet, 2026-11-03.
- [ ] **Kitchen screens and displays send no health report** to Fleet (no
  terminal token). Waits on code. Source: memory note admin-fleet, per notes
  of 2026-11-03 (not checked in the device apps).
- [ ] **Device centre, rest of Phase 3**: one page per payment provider with
  per-way switches, licence transfer, and a dashboard with takings, health,
  error and payment-success charts per venue and site. Terminals, Card
  payments, Fleet and Server are built. Waits on code (and the owner's
  priority). Source: docs/PLAN-2026-11-04-stripe-tap-and-device-admin.md,
  2026-11-04.
- [ ] **Stage 2: open a venue's back office as its manager**
  (`venues.signin`): the permission exists, no route uses it. Waits on code.
  Source: [src/roles.js](src/roles.js), 2026-10-05.
- [ ] **Subscriptions wording after the Stripe move**: check `/api/subs` and
  the page text still match (Dojo wording in code). Waits on code. Source:
  docs/OWNER-REQUESTS.md, 2026-12-01 row.
- [ ] **Fill the missing settings into .env.example** (`WEB_API`,
  `SUBS_SERVICE_KEY`, `RELEASES_DIR`, `RELEASES_SECRET`). Waits on code.
  Source: this README, 2026-12-08.
