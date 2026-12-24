# Vesopa Gift

Vesopa Gift is the online shop where a venue sells gift vouchers (any amount, or a named experience) and event tickets. It has a white-label shop per venue at `https://gift.vesopa.com/<venue-slug>`. Buyers pay into the venue's own Dojo account. Recipients get an email with a code, a QR code, a PDF and an Apple Wallet pass, and they spend the voucher at a Vesopa till. Venue managers and Vesopa staff use a console at `/admin`, and buyers can sign in to see what they bought at `/account`. It is one Node/Express process (`src/server.js`) listening on `127.0.0.1:5070` behind nginx on the live Hestia box, beside the back office. The old address `gift.vesopaepos.com` 301s to `gift.vesopa.com` (since 2026-09-17). Version **1.0.0** (`package.json`).

More detail: [PLAN.md](PLAN.md) (the plan and phases, 2026-09-13/14) and [DEPLOY.md](DEPLOY.md) (live setup, 2026-09-14). Parts of DEPLOY.md are out of date. See "Where it runs" below.

## How it fits with the other Vesopa apps

- **The back office (`vesopa_server`) keeps the money.** A paid voucher is issued as an ordinary gift card in the venue's EPOS (`epos_gift_cards`, ledger `epos_gift_card_txns`, in the back office's MySQL database). Gift never reads that database. It calls `/api/integrations/gift` ([vesopa_server/src/gift_integration.js](../vesopa_server/src/gift_integration.js)) for venue branding, card issue/void/lookup, reports, and Dojo payments that use the venue's own sealed Dojo key. The Dojo key never leaves the back office. There is one balance, not two.
- **Tills redeem vouchers as gift cards.** A till redeems a voucher through the normal Gift Card tender, using the back office's commerce API in [vesopa_server/src/commerce.js](../vesopa_server/src/commerce.js): `/api/gift-cards/lookup`, `hold`, `capture`, `release`, `reverse` (plus the old `redeem`). Gift itself has no till API. The QR on a voucher is the plain code, so a hand scanner can type it in.
- **Tickets live only in Gift** (`gift_tickets`). They are checked in on the door page at `/admin/v/<office>/door/<event>`. The till never sees them.
- **Vesopa Auth (`auth.vesopa.com`)** provides sign-in for two clients. "Vesopa Gift" (slug `vesopa-gift`, id 36, self-enrolment off, roles `owner`/`support`/`venue`, [schema_017](../vesopa_auth/schema/schema_017_gift_client.sql)) is for the console. "Vesopa Gift Shop" (`vesopa-gift-shop`, open, [schema_019](../vesopa_auth/schema/schema_019_gift_shop_client.sql)) is for buyers. Callbacks on gift.vesopa.com are registered in [schema_023](../vesopa_auth/schema/schema_023_menu_and_gift_hosts.sql).
- **admin.vesopa.com (`vesopa_admin`)** lists venues and switches a venue's shop on or off through `/api/admin` ([vesopa_admin/src/apps/gift.js](../vesopa_admin/src/apps/gift.js)). When `ADMIN_CONSOLE_URL` is set, the console's own Venues switches link there.
- **Database:** Gift has its own MySQL/MariaDB database, `vesopa_giftdb` (DEPLOY.md name). After the 2026-09-17 move to the cloud box, Hestia prefixes it as `vesopasoftware_giftdb` (per [tool/migrate_old_box.py](../tool/migrate_old_box.py); not checked on the server). Schema: [schema/schema.sql](schema/schema.sql).
- **Shared files** are copied in, not imported: `src/activity_log.js` (from [tool/sync-activity-log.sh](../tool/sync-activity-log.sh)) and `public/vesopa-cookies.*` (from [shared/cookie-notice/sync.sh](../shared/cookie-notice/sync.sh)).

## APIs and connections

### (a) Routes it serves

Public base URL: `https://gift.vesopa.com` (`BASE_URL`). nginx proxies it to `127.0.0.1:5070` (`PORT`). A venue's own domain (`gift_venues.custom_domain`) gets its shop at the root: `server.js` rewrites `/x` to `/<slug>/x`.

| Area / caller | Prefix | Main endpoints | File |
| --- | --- | --- | --- |
| Public site (anyone) | `/` | `GET /` (product page on BASE_URL host only), `/sitemap.xml`, `/robots.txt`, `/health`, `/vendor/jsQR.js`, static `public/` | `src/site.js`, `src/server.js` |
| Shop pages (buyers) | `/:slug` | `GET /:slug`, `GET /:slug/buy[/:productId]`, `GET /:slug/terms`, `GET /:slug/events/:eventId` | `src/shop.js` |
| Checkout (buyers) | `/:slug` | `POST /:slug/buy[/:productId]` and `POST /:slug/events/:eventId` (rate-limited; the order is created and the buyer is redirected to Dojo), `GET /:slug/pay/:publicId`, `GET /:slug/paid/:publicId`, `GET /:slug/paid/:publicId/status.json` | `src/shop.js`, `src/payments.js` |
| Voucher / ticket lookup (recipients) | `/v`, `/t`, `/:slug/balance` | `GET /v/:token`, `GET /v/:token/voucher.pdf`, `GET /t/:publicId`, `GET /t/:publicId/tickets.pdf`, `GET/POST /:slug/balance` (10 a minute), `GET /u/:officeId/:file` (venue uploads) | `src/shop.js` |
| Buyer account (Continue with Vesopa) | `/account` | `GET /account`, `/account/start`, `/account/callback`, `POST /account/signout`, `GET /account/signed-out`, `POST /account/lines/:id/resend` | `src/account.js` |
| Staff console (owner, support, venue roles) | `/admin` | sign-in `/admin/start`, `/admin/callback`, `/admin/signout`; owner: `/admin/website`, `/admin/venues`, `/admin/venues/:officeId/enable\|disable`, `/admin/staff[/remove]`; per venue `/admin/v/:officeId` with `orders`, `orders/:orderId/lines/:lineId/{send-now,reschedule,address,release,refund}`, `export/orders.csv`, `vouchers`, `experiences`, `designs`, `settings`, `events`, `events/:eid/{cancel,guests}`, `door/:eid/{scan,undo,guests.json,count}` | `src/admin.js` |
| admin.vesopa.com (service) | `/api/admin` | `GET /venues`, `POST /venues/:officeId/enable`, `POST /venues/:officeId/disable`; Bearer `ADMIN_SERVICE_KEY` (503 if it is unset or shorter than 32 chars), person in `X-Vesopa-Admin` | `src/admin_api.js` |
| Back office / till integration | none | Gift serves no till API. The till talks to the back office (see above). | n/a |
| Webhooks | none | There is no Dojo webhook. An order counts as paid only when the back office reports the Dojo intent as Captured. The return page and a 30-second sweep (`src/scheduler.js`) poll for it. | `src/payments.js`, `src/scheduler.js` |

### (b) What it connects to

| Service | Host | Direction | Auth (names only) | Code |
| --- | --- | --- | --- | --- |
| Back office gift API | `EPOS_API`, loopback `http://127.0.0.1:5060` + `/api/integrations/gift` | Gift calls out | Bearer `GIFT_SERVICE_KEY` (same value in the back office `.env`; unset → 503, wrong → 401) | `src/epos.js` (uses `node:http`, not `fetch`, because 5060 is a "bad port"), other end `vesopa_server/src/gift_integration.js` |
| Back office branding (logos, fonts) | `BACKOFFICE_ORIGIN` (default `https://backoffice.vesopaepos.com`), `BRAND_ORIGINS` (default `menu.vesopa.com menu.vesopaepos.com`) | buyer's browser loads | none (public files); allowed by CSP | `src/security.js`, `src/venues.js` (brand cached 10 min) |
| Dojo (card, Apple Pay, Google Pay) | `pay.dojo.tech` checkout | buyer is redirected there; the back office calls the Dojo API | venue's sealed Dojo key held by the back office only | `src/payments.js`, `vesopa_server/src/dojo_client.js` |
| Vesopa Auth, console | `VESOPA_AUTH_ISSUER` (`https://auth.vesopa.com`) | OIDC + PKCE, JWKS fetched | `VESOPA_AUTH_CLIENT_ID`, `VESOPA_AUTH_CLIENT_SECRET` (secret minted into `/root/vesopa-gift-client.secret` on the Auth box) | `src/oidc.js`, `src/admin.js` |
| Vesopa Auth, buyers | same | OIDC | `VESOPA_AUTH_SHOP_CLIENT_ID`, `VESOPA_AUTH_SHOP_CLIENT_SECRET` (`/root/vesopa-gift-shop-client.secret` on the Auth box) | `src/account.js` |
| admin.vesopa.com | calls in on loopback (`GIFT_API` in vesopa_admin) | in | `ADMIN_SERVICE_KEY` here = `GIFT_SERVICE_KEY` in vesopa_admin `.env` | `src/admin_api.js` |
| MySQL / MariaDB | `DB_HOST`:`DB_PORT`, db `DB_NAME` (`vesopa_giftdb`) | out | `DB_USER`, `DB_PASSWORD` | `src/db.js` |
| Mail (SMTP) | `SMTP_HOST`:`SMTP_PORT` (menu's customer mailbox, `menu@vesopaepos.com` per DEPLOY.md) | out | `SMTP_USER`, `SMTP_PASSWORD`, `MAIL_FROM`; From name is the venue, Reply-To is the venue's address | `src/mail.js`, `src/emails.js` |
| Wallet passes | back office `/wallet/c/…` (Apple only) | link in email; voucher art sent at issue as PNG strips | through the gift API key | `src/strips.js`, `src/fulfil.js`, `vesopa_server/src/gift_integration.js` |

Other env vars: `NODE_ENV`, `SESSION_SECRET` (HMACs in URLs; sessions are DB rows), `GIFT_TEST_OFFICES` (test venues, `9`), `ADMIN_CONSOLE_URL`, `UPLOADS_DIR`, `ACTIVITY_LOG_DIR`, `GIFT_SCHEDULER=off`, `GIFT_SWEEP_MS`, `MAIL_CAPTURE_DIR` (tests). See [.env.example](.env.example). Note that `.env.example` sets `BASE_URL=https://gift.vesopa.com`.

## Structure

```
vesopa_gift/
  DEPLOY.md          live box setup, .env names, deploy and verify commands, pitfalls
  PLAN.md            the plan, phases, owner decisions, VAT and legal notes
  .env.example       every env var, no values
  design/            Claude Design screens (*.dc.html, canvas.json) and source pictures, drawn before the build
  public/            static files: css/ (shop, admin, site), js/ (shop, admin, door scanner, theme), img/ (built-in designs, site shots, icon), vesopa-cookies.* (shared cookie notice)
  schema/schema.sql  the whole Gift database, re-runnable (deploy applies it twice)
  scripts/
    deploy.py          send code to the live box, back up DB, schema twice, restart, health
    verify-live.py     buy, spend, refund on the live test venue, then remove everything
    venue-access.js    owner's switches from a server shell (list/enable/disable/staff/unstaff)
    backfill-art.js    send pass art for vouchers issued before it existed
    seed-live.py, seed-sample.js   ten days of sample trading on the live test venue (and --remove)
    local-harness.js, shots.py     run the whole product locally with sample data; screenshot every page
  src/
    server.js          Express app, routing order, own-domain rewrite, starts scheduler
    config.js          env vars read once
    shop.js            public shop, checkout, balance, voucher and ticket pages, PDFs
    account.js         buyers' sign-in and My vouchers
    admin.js           staff console (venues, orders, refunds, designs, experiences, events, door)
    admin_api.js       admin.vesopa.com service API
    site.js            gift.vesopa.com product page and its owner-edited content
    epos.js            client for the back office's /api/integrations/gift
    payments.js        Dojo intent once per order, paid check, refunds
    orders.js          validates what was chosen; prices decided server-side
    fulfil.js          issue cards, make tickets, send receipts and deliveries
    scheduler.js       30 s sweep: payments, retries, scheduled sends, expiry of unpaid orders
    venues.js          venue rows, brand cache, slugs, own domains
    emails.js, mail.js email templates and SMTP sending
    pdf.js, qr.js, png.js, strips.js   voucher/ticket PDFs, QR (SVG and PNG), Wallet strip images
    oidc.js, session.js, last.js       Auth client, console sessions, "Continue as" cookie
    security.js        CSP and headers, in-memory rate limiter
    activity_log.js    shared activity log (synced copy, do not edit here)
    db.js, util.js     MySQL pool, small helpers
  test/
    e2e.test.js        real gift + real back office, scratch DBs, fake Dojo, captured mail
    epos-port.test.js  keeps the EPOS client working on port 5060
    lib/stack.js       builds that test stack (uses vesopa_server's node_modules)
  views/             EJS: shop/ (buyer pages), admin/ (console), _theme.ejs
  package.json       scripts and dependencies; node_modules/ is made by npm install (not in git)
```

`uploads/` (venue banners, designs, event pictures, `strips/`), `backup/`, `logs/` and `.env` exist only on the server.

## Build, run, test, deploy

```bash
cd vesopa_gift
npm install
npm run dev      # node --watch src/server.js
npm start        # node src/server.js (needs a .env; warns if SESSION_SECRET, GIFT_SERVICE_KEY, DB_USER are unset)
npm test         # node --test test/
```

The end-to-end test needs the local MariaDB with the `vesopa_live_shape` structure copy and `vesopa_server/node_modules`, run with `EXPRESS_TEST_USER=vesopa_test EXPRESS_TEST_PASS=vesopa_test node test/e2e.test.js`. Without them it is skipped, not failed. The back office has its own Gift test: `vesopa_server/test/gift-shop.test.js`.

Deploy, from the repo root (see [DEPLOY.md](DEPLOY.md)):

```bash
python vesopa_gift/scripts/deploy.py            # dry run
python vesopa_gift/scripts/deploy.py --apply    # backup DB, send src/views/public/schema + package files, npm ci if lock changed, schema twice, pm2 restart, health
python vesopa_gift/scripts/verify-live.py       # live check on the test venue, cleans up after itself
```

- `deploy.py` reads the SSH login through `.claude/skills/vesopa-ops/scripts/vesopa_ssh.py` (`VESOPA_SSH_HOST`, `VESOPA_SSH_PASSWORD` in `.env.claude-tools`). It never sends `.env` or `uploads/`.
- A change to `vesopa_server/src/gift_integration.js` is a back-office deploy: `python tool/deploy_memberships.py --backoffice` (see [RELEASING.md](../RELEASING.md), section 1).
- `python tool/deploy_memberships.py --admin` also ships Gift's `src/admin_api.js`, `server.js`, `admin.js`, `config.js` and `views/admin/venues.ejs` to the gift app, via [vesopa_admin/scripts/remote-install.sh](../vesopa_admin/scripts/remote-install.sh), and sets `ADMIN_SERVICE_KEY`.
- [tool/deploy_websites_cookie_notice.py](../tool/deploy_websites_cookie_notice.py) deploys the shared cookie notice into `public/`.
- [RELEASING.md](../RELEASING.md) has no Gift section. No `.github/workflows/*.yml` touches Gift.

Warnings carried over from DEPLOY.md:
- **Never** create a Hestia "Node quickapp" (`v-add-nodejs-app`) for this domain. It rewrites `.env` with a stub. The nginx include is written by hand.
- Do not switch the EPOS client to `fetch()`. Port 5060 is on its bad-port list.
- To take it down, run `pm2 stop vesopa_gift`, or `v-suspend-web-domain` the domain. Sold cards keep working at the till either way.

### Where it runs

| | DEPLOY.md (2026-09-14) | Current, per later tools (not checked on the server) |
| --- | --- | --- |
| Box | old EPOS box `hosting.onzep.uk` (3.72.113.21), Hestia user `vesopa` | cloud box (cloud.vesopa.com), Hestia user `vesopasoftware` ([tool/migrate_old_box.py](../tool/migrate_old_box.py), 2026-09-17) |
| App dir | `/home/vesopa/web/gift.vesopaepos.com/private/nodeapp` | `/home/vesopasoftware/web/gift.vesopaepos.com/private/nodeapp` ([remote-install.sh](../vesopa_admin/scripts/remote-install.sh), 2026-10-05) |
| Database | `vesopa_giftdb` | `vesopasoftware_giftdb` |
| Port | 5070 | the port in that app's config, default 5070 (`portof "$GIFT" 5070`) |
| pm2 | root's pm2, name `vesopa_gift` | not confirmed |

`scripts/deploy.py` still has `REMOTE = /home/vesopa/...`. It refuses to run if that folder has no `.env`.

## Status

- 2026-09-13: Phase 0 (safer gift cards and the issuing API in the back office) went live, per PLAN.md.
- 2026-09-14: shop live at gift.vesopaepos.com, with vouchers, experiences, designs, scheduled delivery, PDF, email, refunds, console and CSV. Phase 3 (events, tickets, door scanner) went live the same day. `verify-live.py` passed 8 of 8 on live. The shop is on for the **test venue only** (office 9, The Vesopa Kitchen, `/vesopa-kitchen`, Dojo sandbox). No real venue was switched on as of PLAN.md (2026-09-14), and nothing later in the repo says one has been.
- 2026-09-14: till hold/capture/release/reverse built into EPOS 1.7.7.0 (Phase 2). The till is now on 1.16.x, and the `hold` API is used by `vesopa_epos/lib/data/commerce.dart`.
- 2026-09-15: buyer accounts (My vouchers), the pass showing the voucher's design, banners, light/dark themes, door undo, and sample trading for the test venue.
- 2026-09-17: moved to gift.vesopa.com with a public product page (plans £29/£49/£79 + £99 setup, editable at `/admin/website`). The old host 301s. The same day the old box was migrated onto the cloud box.
- 2026-09-27: activity log. 2026-10-03: shared cookie notice.
- 2026-10-05: admin API for admin.vesopa.com, and the console links there when `ADMIN_CONSOLE_URL` is set.
- 2026-11-23: dependency bump (Dependabot #82, `package.json`/`package-lock.json`). It is not known whether this was deployed.

## What's left

- [ ] **Fix the deploy target.** `scripts/deploy.py` and DEPLOY.md still point at the old box path `/home/vesopa/...`. The app moved to user `vesopasoftware` on the cloud box (migrate_old_box.py 2026-09-17, remote-install.sh 2026-10-05). Check on the server, then update both. Waits on: code.
- [ ] **Deploy the 2026-11-23 dependency bump** if it has not been (built, not known to be deployed; git log). `deploy.py` runs `npm ci` when the lock file changed. Waits on: code + owner's go-ahead.
- [ ] **First real venue.** The owner switches it on and names its manager. The venue adds its own Dojo key in the back office, because the platform key only takes sandbox payments. Source: PLAN.md "Where it stands" and "Needed from the owner" #7, 2026-09-14. Waits on: owner and a venue.
- [ ] **Confirm Dojo online payments** are on for each venue's Dojo account (PLAN.md "Needed from the owner" #5, 2026-09-13). Waits on: Dojo / venue.
- [ ] **Refuse tills without a token** (`COMMERCE_REQUIRE_TERMINAL=1` in the back office), once no till older than 1.7.7.0 calls in. Source: PLAN.md 2026-09-14. Tills are now 1.16.x, but whether it is set on live is not checked. Waits on: owner.
- [ ] **Selling a voucher at the till.** Left out on purpose until the venue's accountant says how it shows on the Z report and VAT return. Source: PLAN.md 2026-09-14. Waits on: owner / accountant.
- [ ] **VAT and legal sign-off.** Each product is marked multi- or single-purpose, confirmed by an accountant. Terms, refund/cancellation and privacy notice are reviewed by a solicitor. Expiry advice. Source: PLAN.md "Money, tax and law", 2026-09-13. Waits on: owner.
- [ ] **Camera scanning at the till.** Deferred; a hand scanner works today. Source: PLAN.md 2026-09-14. Waits on: code (Go scanning plans per notes of 2026-10-27).
- [ ] **A venue's own domain** (`vouchers.<venue>.co.uk`). The code answers for `gift_venues.custom_domain`, but there is no console field (SQL only). Each domain needs a Hestia domain + certificate, which the owner approves per venue. The public page already sells an "Own domain" plan. Source: PLAN.md 2026-09-14, src/server.js. Waits on: owner + code.
- [ ] **Experience vouchers spent by item at the till**, with revenue reported against what was served. The shop sells experiences, but the till spends them as money as far as this repo shows. Source: PLAN.md Phase 2, 2026-09-13. Waits on: code.
- [ ] **Google Wallet passes.** Passes are Apple only until a Google Wallet issuer is set up. Source: DEPLOY.md 2026-09-14. Waits on: owner (issuer account) + code.
- [ ] **Gift in Auth's product catalogue and back-office entitlements**, so it can be billed and counted at launch. Today the switch lives only in Gift's own DB. Source: PLAN.md 2026-09-13. Waits on: code, at launch.
- [ ] **admin.vesopa.com hand-over.** Per notes of 2026-10-05, `remote-install.sh` failed (MySQL 1045) on its first run. Whether `ADMIN_SERVICE_KEY` and `ADMIN_CONSOLE_URL` are now set in Gift's live `.env` is not checked. Waits on: code / check.
- [ ] **Later, if wanted:** group vouchers across sites, physical gift packs, venues not on Vesopa EPOS (own ledger and open API). Source: PLAN.md 2026-09-13. Waits on: owner decision.
- [ ] Related till items (not this service): the Pontardawe gift card swipe fix in till 1.16.62 has not yet been tried with a real card (docs/OWNER-REQUESTS.md, 2026-12-02; waits on the club). A staff drink slip voucher (back-office `bo_vouchers`, not Gift) would not redeem, cause not proven (per notes of 2026-11-07; waits on the club / a retest).

No TODO or FIXME comments in `src/`, `views/`, `public/js/` or `scripts/`. tasks.md, docs/TASKS-2026-11-05.md, docs/backlog-2026-09.md and docs/plans/ have no open Gift-shop items (only till gift card fixes, already done).
