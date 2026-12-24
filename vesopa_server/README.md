# Vesopa EPOS — server (back office and till API)

`vesopa_server` is the back office and the API behind every Vesopa device. Venue
managers use its back office in the browser at https://backoffice.vesopaepos.com.
Tills, kitchen screens, customer displays, the Express kiosk, Vesopa Go phones
and TVs, the Vesopa Reader and the club loyalty apps all call its API. The same
process also serves the QR menus (menu.vesopa.com and venues' own domains), the
loyalty and members' sites (loyalty.vesopa.com, member.pontardawerfc.com,
member.loughorrfc.site), Apple and Google Wallet passes, printer drives, QR Pay
pages and Vesopa Go's API (go.vesopaepos.com is the same app). It is one Node
(Express 5) process, pm2 name `backoffice.vesopaepos.com`, port 5060, on the
Vesopa Cloud box (HestiaCP panel user `vesopasoftware`, app folder
`/home/vesopasoftware/web/backoffice.vesopaepos.com/private/nodeapp`). Staging is
`staging.backoffice.vesopaepos.com` with its own database. Version in
`package.json`: **1.0.0** (not bumped per release; the deployed state is the git
commit). Node version: see `.nvmrc`.

## How it fits with the other Vesopa apps

- **Database:** one MySQL/MariaDB database, named by `DB_NAME` in the server's
  `.env` (`vesopa_eposdb` in `deploy.sh` and the old box; on the Cloud box the
  name comes from `.env` and was not checked here). Tables are `epos_*` (till
  data, sales, stock), `bo_*` (back office, devices, readers, licences) and
  feature tables from `schema/`.
- **Device apps that call it:** the Windows till `vesopa_epos`, kitchen
  `vesopa_epos_kitchen`, customer display `vesopa_epos_display`, kiosk
  `vesopa_express`, Vesopa Go `vesopa_go` (phone, iPad, Android TV), the club
  apps (`PontardaweRFC`, `LoughorRFC`, built from `vesopa_loyalty`), and the
  Vesopa Reader firmware (`vesopa_go/vesopa_reader/`).
- **Other Vesopa servers that call it:** admin.vesopa.com (`vesopa_admin`,
  `/api/admin/*` with `ADMIN_SERVICE_KEY`), Vesopa Gift (`vesopa_gift`,
  `/api/integrations/gift` with `GIFT_SERVICE_KEY`), Vesopa Auth
  (`vesopa_auth`, member deletion through `/privacy/v1/*`, signed with
  `VESOPA_PRIVACY_SECRET`), Metric (`/partner/v1/memberships/*`, partner keys).
- **What it calls:** Vesopa Auth (auth.vesopa.com) for "Continue with Vesopa"
  and licence entitlements; vesopaepos.com's subscriptions on the same box
  (Dojo webhook forward); card acquirers (Dojo, Teya, Stripe, Barclaycard,
  Paymentsense Connect); Google Wallet, Apple Wallet/APNs, Firebase/FCM, WNS,
  Web Push; DeepSeek and Gemini (AI); SMTP mail.
- **vesopaepos.com** (`vesopa_web`, :5065) forwards `/t/`, `/m/`, `/o/` and
  `/api/public/dinein/` to this server through nginx (see
  [deploy/README.md](deploy/README.md)).
- Sign-in code for devices is copied into each app, not shared (see
  `lib/data/vesopa_sso.dart` in each Flutter app).

## APIs and connections

### Public base URLs and ports

| Address | What answers there |
| --- | --- |
| https://backoffice.vesopaepos.com | Back office SPA (`/`), every API below, `/health`, WebSocket `/ws` |
| https://staging.backoffice.vesopaepos.com | Staging copy, own database |
| https://go.vesopaepos.com | Vesopa Go's API base: the same app |
| https://menu.vesopa.com (`MENU_HOST`; code default `menu.vesopaepos.com`) | QR menus `/m/:slug`, `/t/:publicId`, `/o/:publicId`, Vesopa Menu site and editor |
| https://loyalty.vesopa.com (`LOYALTY_HOST`) | Loyalty apps `/<venue>/`, public site, privacy, support |
| member.pontardawerfc.com, member.loughorrfc.site (`LOYALTY_VENUE_HOSTS`) | Members' sites (src/member_web.js) |
| vesopaepos.com `/t/ /m/ /o/ /api/public/dinein/` | Proxied here by nginx |
| `PRINT_HOST` (default backoffice.vesopaepos.com) | Printer drives `/print/:code`, IPP `/ipp/print/...`, `/print-profile/:token` |
| 127.0.0.1:5060 | The process itself (`PORT`), behind HestiaCP's nginx |

`src/loyalty_host.js` and `src/menu_host.js` gate the loyalty and menu hosts:
only their own pages and a short list of API prefixes pass through.

### Routes this server serves

Prefixes are taken from the route files. "terminal token" means a till,
kitchen, display, kiosk or Go device token from commissioning; "user" means a
signed-in back-office user (JWT from `/api/login` or Continue with Vesopa).

**Tills (Windows till, kitchen, display, kiosk) — terminal token**

| Prefix | Main endpoints | File |
| --- | --- | --- |
| `/till/*` (also `/products.json`, `/floor.json`, `/orders`) | `GET /till/products`, `POST /till/orders` (idempotent on the order UUID), `/till/receipts`, `/till/customers`, `/till/staff`, `/till/floor`, `/till/floor/tables`, `/till/floor/rooms/:id`, `/till/voids`, `/till/wastage`, `/till/events`, `/till/deals`, `/till/departments`, `/till/error-reasons`, `/till/void-reasons`, `/till/permission-groups` | src/server.js |
| `/api/till/*` | `screens`, `modifiers`, `fonts`, `font`, `denominations`, `dojo-settings`, `card-transactions`, `staff-drinks`, `open-bills`, `clerk-session(s)`, `clock`, `kitchen/*`, `teya/*`, `stripe/*`, `barclaycard/*` | screens.js, modifiers.js, fonts.js, denominations.js, dojo_settings.js, staff_drinks.js, terminals.js, kitchen.js, teya.js, stripe.js, barclaycard.js |
| `/till/kitchen/*` | `board`, `display`, `modes`, `tickets`, `view`, `print-queue` (Go tickets for till printers) | kitchen.js, kitchen_prints.js |
| `/till/cards/*`, `/till/gym/*`, `/till/memberships/*`, `/till/classes/*`, `/till/events/*`, `/till/express/*`, `/till/dinein/*`, `/till/wallet/passes`, `/till/modules`, `/till/devices`, `/till/seat`, `/till/health`, `/till/demo/token` | Swipe cards, gym door, memberships, classes, tickets, kiosk orders, menu orders, passes, modules, seats, health | cards.js, gym.js, memberships.js, events.js, express_kiosk.js, dinein.js, wallet_apple_service.js, modules.js, devices.js, device_health.js, demo_venue.js |
| `/api/gift-cards/*`, `/api/vouchers/*`, `/api/deposits/*`, `/api/loyalty/*`, `/api/promotions`, `/api/rules`, `/api/tender-settings`, `/api/lan/snapshot` | Gift card hold/capture/release/reverse/redeem/load, vouchers, deposits, loyalty points and schemes, promotions | commerce.js |
| `/api/terminal/vesopa/*`, `/api/kitchen/vesopa/*`, `/api/display/vesopa/*`, `/api/express/vesopa`, `/api/go/vesopa`, `/api/vesopa/confirm` | Commissioning a device with a Vesopa account (ID token in, scoped device token out) | terminal_vesopa.js |
| `/api/terminal/license`, `/api/terminal/relicense`, `/api/device/terminal(s)`, `/api/device/link` | Licensing a terminal by access key | terminal_licences.js |
| `/api/licence/*`, `/api/display/login`, `/api/lan/*` | Licence state, display sign-in, local link (main till, commands, reports, support code) | licences.js, display_link.js, lan.js |
| `/api/express/*`, `/express/board` | Kiosk sessions, meals, orders, commission; collection board | express_kiosk.js, express_board.js |
| WebSocket `/ws` | Server-to-device push (kitchen, open bills, table status) | src/server.js |

**Vesopa Go (phones, iPads, TVs) — Go terminal token**

| Prefix | Main endpoints | File |
| --- | --- | --- |
| `/api/tap/*` | `config`, `register`, `device(s)`, `payments` (Dojo Tap to Pay), `machine-refunds`, `reports` (all back-office reports, PIN checked), `layouts`, `photos`, `receipts`, `customers`, `today`, `client-log`, `qr` (QR Pay) | tap.js, layout_ai.js, qr_pay.js |
| `/api/go/onboarding/*` | Sign-up: business, Stripe Connect account, Stripe Identity, licence trial (`/licence/trial`) | go_onboarding.js |
| `/api/go/mode*`, `/api/go/device-modes` | What a Go device runs as (EPOS, Kitchen, Display) | go_modes.js |
| `/api/go/screen(s)/*` | Phone as remote for TVs; `GET /api/go/screen/keys` (TV collects keys) | go_remote.js |
| `/api/go/terminal(s)` | Go as a card terminal | go_terminal.js |
| `/api/go/readers/*`, `/api/go/credentials/*`, `/api/go/audit` | Vesopa Reader: pair, jobs (`read`, `pay`, `identify`), cancel, `stripe-test`; member and staff cards; approvals log | vesopa_reader.js, reader_credentials.js, reader_staff.js |
| `/api/stripe/*`, `/api/till/stripe/*` | Stripe Terminal connection token, readers, reader payments, Google Pay, refunds (note: under `/api`, not `/till`) | stripe.js |

**Vesopa Reader (ESP32 + PN532) — reader token**

| Prefix | Main endpoints | File |
| --- | --- | --- |
| WebSocket `/api/reader/ws` (TLS) | Live link: jobs and cancels pushed down, hello, results, logs and taps up | vesopa_reader.js |
| `/api/reader/*` | `hello`, `jobs` (long poll 20 s), `jobs/:job/result`, `logs`, `claim` (pairing code in, token out; no token yet) | vesopa_reader.js |

Rate limited with `express-rate-limit` (240 a minute per device). NTAG 424 DNA
secure taps are checked in `src/reader_sun.js`; reader roles (till, check-in,
staff clock, kiosk) in `src/reader_roles.js`; test payments re-made in Stripe's
sandbox in `src/reader_stripe_test.js`.

**Back office (browser SPA) — user JWT**

| Prefix | Area | File |
| --- | --- | --- |
| `POST /api/login`, `/api/password/*`, `/auth/vesopa*`, `/api/public/backoffice` | Sign-in (password or Continue with Vesopa), reset | server.js, passwords.js, backoffice_auth.js |
| `/api/products`, `/api/customers`, `/api/users`, `/api/branding`, `/api/till-settings`, `/api/receipts`, `/api/sales`, `/api/voids`, `/api/allergens`, `/api/live` | Catalogue, customers, users, branding, till settings | backoffice.js |
| `/api/screens/*`, `/api/modifier-groups`, `/api/fonts`, `/api/denominations`, `/api/price-levels/*`, `/api/import/*`, `/api/floor/*`, `/api/mix-match`, programming lists | Screen programming, schedules, modifiers, fonts, price levels, imports, floor plan, tax, vouchers, mix & match | screens.js, screen_schedules.js, modifiers.js, fonts.js, denominations.js, price_levels.js, imports.js, customer_import.js, programming.js |
| `/api/reports/*`, `/api/analytics/*`, `/api/dashboard/layout`, `/reports/end-of-day` | Report catalogue, run, export, schedules; charts | reports.js, report_builders*.js, report_schedules.js, analytics.js, dashboard_layout.js, server.js |
| `/api/stock/*` and stock documents | Suppliers, ledger, counts, deliveries, wastage | stock.js, stock_effects.js |
| `/api/permission-groups`, `/api/user-roles`, `/api/me/access`, `/api/sites`, `/api/till-sites`, `/api/admin/support-staff` | Permissions, sites, support logins | permissions.js, sites.js, till_sites.js |
| `/api/dojo-settings`, `/api/card-transactions`, `/api/teya/*`, `/api/teya-settings`, `/api/stripe/*`, `/api/stripe-settings`, `/api/barclaycard/*`, `/api/payment-providers`, `/api/qr-pay/*` | Card provider set-up per venue and per till | dojo_settings.js, online_checkout.js, teya.js, stripe.js, barclaycard.js, qr_pay.js |
| `/api/devices/*`, `/api/terminals/*`, `/api/print-drives/*`, `/api/display-adverts/*`, `/api/backoffice/readers/*`, `/api/backoffice/credentials`, `/api/backoffice/reader-sun-keys`, `/api/backoffice/reader-audit`, `/api/backoffice/reader-checkins` | Devices page (tabs), terminals and access keys, printer drives, display adverts, Vesopa Readers and cards | devices.js, terminal_licences.js, print_drive.js, display_adverts.js, vesopa_reader.js, reader_*.js |
| `/api/memberships/*`, `/api/classes/*`, `/api/events/*`, `/api/gym/*`, `/api/cards/*`, `/api/modules` | Memberships, classes, events and tickets, gym, swipe cards, modules | memberships.js, events.js, gym.js, cards.js, modules.js |
| `/api/wallet/*`, `/api/loyalty-app/*`, `/api/loyalty/schemes` | Wallet pass design and programs, loyalty app messages | wallet.js, loyalty_app.js, commerce.js, loyalty_schemes.js |
| `/api/dinein/*`, `/api/kitchen/*` | QR menu editor and orders, kitchen screens, users, routing | dinein.js, kitchen.js |
| `/api/activity*`, `/api/timesheets`, `/api/open-bills`, `/api/demo/*`, `/api/app-versions`, `/api/app-installs` | Activity log, time clock, open bills, practice venue, app versions | activity.js, terminals.js, demo_venue.js, app_updates.js |

**admin.vesopa.com — `ADMIN_SERVICE_KEY` (or a platform-admin user)**

`/api/admin/*`: `offices` (venues, status, charges, modules, Go mode, print
drives, terminals), `backups`, `invoices`, `holds`, `overview`, `fleet`,
`venue-self-updates`, `app-versions`, `templates`, `modules*`,
`partner-keys`, `insights/briefing|ask|records` (Vesopa AI for the owner,
read-only, permission `insights.view`). Files: admin.js, admin_holds.js,
admin_overview.js, device_health.js, app_updates.js, templates.js, modules.js,
licences.js, owner_ai.js.

**Public web, customers and members — no sign-in, or their own sign-in**

| Prefix | What | File |
| --- | --- | --- |
| `/m/:slug`, `/t/:publicId`, `/o/:publicId`, `/legal/:kind`, `/api/public/dinein/*`, `/auth/callback` | QR menus, ordering, order tracker, code sign-in, Vesopa sign-in | dinein_pages.js, dinein.js, dinein_otp.js, dinein_auth.js |
| `/pay/:code` | QR Pay: a customer pays a bill on their phone | qr_pay.js |
| `/api/public/events/*`, `/api/public/barclaycard/*`, `/membership/paid` | Tickets online, Barclaycard checkout, membership payment return | events.js, barclaycard.js, memberships.js |
| `/loyalty/v1/*`, `/app/:slug`, `/app/vesopa/*` | Loyalty app API (sign-in, account, passkeys, points, push registration) | loyalty_app.js, loyalty_auth.js, loyalty_account.js, loyalty_social.js |
| loyalty.vesopa.com `/`, `/admin`, `/privacy`, `/privacy-choices`, `/support` | Loyalty site and its editor | loyalty_site.js, loyalty_privacy.js, loyalty_support.js |
| members' site `/`, `/account`, `/activity`, `/classes`, `/news`, `/venue`, `/wallet/:kind`, `/signin/:step` | Server-drawn members' site | member_web.js, member_web_views.js |
| `/wallet/c/*`, `/wallet/s/*`, `/wallet/apple`, `/wallet/balance|member|offers|rewards`, `/assets/wallet/*`, `/api/qr.svg` | Pass download links, pass pages, pass art | wallet_apple_service.js, wallet.js, wallet_pages.js |
| `/print/:code`, `/ipp/print/*`, `/print-profile/:token` | Printer drives (upload a file, IPP from a phone, iOS printer profile) | print_drive.js, ipp.js, profile_signing.js |
| `/activity/v1/*` | Device activity log upload | activity.js |
| `/health`, `/.well-known/apple-developer-merchantid-domain-association` | Health, Apple Pay domain file | server.js |

**Webhooks and callbacks (called by third parties)**

| Path | Caller | Check |
| --- | --- | --- |
| `POST /api/webhooks/dojo/:environment` (`sandbox`, `live`) | Dojo | HMAC-SHA256 over raw body, `DOJO_WEBHOOK_SECRET_SANDBOX` / `_LIVE` (dojo.js). Verified events naming a payment intent are forwarded to `VESOPA_SUBS_WEBHOOK_URL` (default 127.0.0.1:20006, vesopaepos.com subscriptions) |
| `POST /api/stripe/webhook` | Stripe | `STRIPE_WEBHOOK_SECRET` / `STRIPE_LIVE_WEBHOOK_SECRET` (stripe.js) |
| `GET /api/teya/oauth/callback` and Teya online return URLs (`TEYA_WEBHOOK_BASE`) | Teya | teya.js |
| `POST /wallet/google/callback` | Google Wallet (save/delete) | Google's signature (wallet.js, wallet_google_state.js) |
| `/v1/devices/*`, `/v1/passes/*`, `/v1/log` | Apple Wallet web service | Pass auth token (wallet_apple_webservice.js) |
| `/privacy/v1/*` | Vesopa Auth deletion requests | `VESOPA_PRIVACY_SECRET` (privacy_provider.js) |
| `/partner/v1/memberships/*` | Metric | Partner keys (memberships.js) |
| `/api/integrations/gift/*` | Vesopa Gift | `GIFT_SERVICE_KEY` (gift_integration.js; 503 until set) |

### Servers and services it connects to

Values live in the server's `.env` (see [.env.example](.env.example)) or in the
database per venue. Only names are given here.

| Service | Host | Direction | Auth (name only) | Code |
| --- | --- | --- | --- | --- |
| MySQL / MariaDB | `DB_HOST`:`DB_PORT`, database `DB_NAME` | server → DB | `DB_USER`, `DB_PASSWORD` | src/server.js and every module (`pool`) |
| Vesopa Auth | auth.vesopa.com (`VESOPA_AUTH_ISSUER`) | server → auth (OIDC code swap, JWKS); auth → server (`/privacy/v1`) | `VESOPA_AUTH_*_CLIENT_ID` / `_SECRET` (backoffice, till, kitchen, display, express, go, loyalty), `VESOPA_PRIVACY_SECRET` | vesopa_oidc.js, vesopa_idtoken.js, backoffice_auth.js, terminal_vesopa.js, dinein_auth.js, entitlements.js, privacy_provider.js |
| admin.vesopa.com | same box | admin → server `/api/admin/*` | `ADMIN_SERVICE_KEY`; `ADMIN_CONSOLE_URL` for links back | auth.js, admin*.js |
| Vesopa Gift | same box (:5070) | gift → server | `GIFT_SERVICE_KEY` | gift_integration.js |
| vesopaepos.com subscriptions | 127.0.0.1:20006 (`VESOPA_SUBS_WEBHOOK_URL`) | server → web (Dojo event forward) | none (only the intent id is sent; web re-reads it from Dojo) | server.js |
| Dojo | api.dojo.tech, pay.dojo.tech (`DOJO_BASE_URL`, `DOJO_TAP_BASE_URL`) | server → Dojo; Dojo → webhook | Per-venue keys in DB (`dojo_settings.js`, `online_checkout.js`); `DOJO_API_KEY`, `EXPRESS_DOJO_API_KEY`, `DOJO_SOFTWARE_HOUSE_ID`, `DOJO_RESELLER_ID`, `DOJO_TAP_*` (Tap to Pay; `DOJO_TAP_BORROW` lets the Kitchen use Pontardawe's key = real money) | dojo_client.js, dojo.js, dojo_settings.js, tap.js, express_kiosk.js, qr_pay.js |
| Paymentsense Connect | `<account>.connect.paymentsense.cloud` | server → Connect | Per-venue key in DB | connect_client.js, dojo_settings.js |
| Teya | api/id/business/cdn.teya.com (sandbox `*.teya.xyz`) | server → Teya; Teya → callbacks | Per-venue OAuth tokens in DB; `TEYA_WEBHOOK_BASE`, `TEYA_SDK_WINDOWS_*` | teya_client.js, teya.js |
| Stripe | api.stripe.com (`STRIPE_API_BASE`) | server → Stripe; Stripe → webhook | `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY`, `STRIPE_LIVE_*`, `STRIPE_WEBHOOK_SECRET`, `STRIPE_READER_TEST_KEY` (reader tests, test key only), `GO_IDENTITY_FLOW`, `GO_IDENTITY_ENV` | stripe_client.js, stripe.js, go_onboarding.js, reader_stripe_test.js |
| Barclaycard Smartpay Fuse (CyberSource REST) | api.smartpayfuse.barclaycard (sandbox api.smartpayfuse-test.barclaycard) | server → Barclaycard | Per-venue keys in DB, HTTP Signature HmacSHA256 | barclaycard_client.js, barclaycard.js |
| Google Wallet | walletobjects.googleapis.com, pay.google.com | server → Google; Google → `/wallet/google/callback` | `GOOGLE_WALLET_ISSUER_ID`, `GOOGLE_WALLET_SA_EMAIL`, `GOOGLE_WALLET_SA_KEY` or `GOOGLE_WALLET_SA_FILE` | wallet_google.js, wallet.js |
| Google Pay | pay.google.com | apps/pages → Google | `GOOGLE_PAY_MERCHANT_ID`, `GOOGLE_PAY_ENV` | stripe.js, qr_pay.js |
| Apple Wallet + APNs | api.push.apple.com (sandbox api.sandbox.push.apple.com) | server → Apple (pass signing, pass push); phones → `/v1/*` | Pass certs in `APPLE_WALLET_CERT_DIR` (`.p12` + `APPLE_WALLET_P12_PASSWORD`), `APPLE_WWDR_CERT`, `APPLE_TEAM_ID`, `APPLE_WALLET_NFC_KEY` (off until Apple issues NFC certs) | wallet_apple.js, wallet_apple_push.js, wallet_apple_webservice.js |
| APNs for the club apps | api.push.apple.com | server → Apple | `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_KEY_PATH` / `APNS_PRIVATE_KEY`, `APNS_TOPIC(S)`, `APNS_ENV` | loyalty_push.js |
| Firebase Cloud Messaging | oauth2.googleapis.com, fcm.googleapis.com | server → Google | `FCM_PROJECT_ID`, `FCM_CLIENT_EMAIL`, `FCM_PRIVATE_KEY` | loyalty_push.js |
| Firebase Auth (phone proof) | securetoken.google.com, googleapis.com certs | server checks tokens | `FIREBASE_PROJECT_ID`, `FIREBASE_WEB_*` | firebase_phone.js |
| Windows push (WNS) | login.live.com | server → Microsoft | `MS_STORE_CLIENT_ID`/`_SECRET` (package SID) | loyalty_push.js |
| Web Push | browser push services | server → browsers | `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` (tool/gen-vapid-keys.js) | loyalty_push.js |
| Apple and Google sign-in (club apps) | appleid.apple.com, Google token keys | apps → server (token check) | `LOYALTY_APPLE_AUDIENCES`, `LOYALTY_GOOGLE_AUDIENCES` | loyalty_social.js, loyalty_auth.js |
| Postcoder SMS | ws.postcoder.com | server → Postcoder | `POSTCODER_API_KEY`, `POSTCODER_SENDER` | dinein_otp.js |
| DeepSeek, Gemini | api.deepseek.com, generativelanguage.googleapis.com | server → AI | `DEEPSEEK_API_KEY`, `GEMINI_API_KEY`, `AI_DAILY_CAP_USD` | src/ai/vesopa_ai.js, layout_ai.js |
| Microsoft Store submission API | manage.devcenter.microsoft.com | CLI → Microsoft | `MS_STORE_TENANT_ID`, `MS_STORE_CLIENT_ID`, `MS_STORE_CLIENT_SECRET` | client.js, cli.js, apps.config.js |
| Mail (SMTP, relayed by the box through SMTP2GO) | `SMTP_HOST`:`SMTP_PORT` | server → mail | `SMTP_USER`, `SMTP_PASSWORD`, `MAIL_FROM`, `MENU_SMTP_USER` | mailer.js, loyalty_email.js |
| Vesopa Reader | reader's own server on the venue Wi-Fi (port 8787, AES-256-GCM) | Go → reader directly; reader → server `/api/reader/*` and `wss://…/api/reader/ws` | Reader token from pairing | vesopa_reader.js |

## Structure

```
vesopa_server/
├── package.json, package-lock.json   Express 5 app; `npm start`, `npm test`
├── .env.example                      Every setting the server reads (copy to .env; .env is gitignored)
├── .nvmrc                            Node version
├── ecosystem.config.cjs              pm2 app (fork mode: the WebSocket state is in memory), PORT 5060
├── deploy.sh / deploy.ps1            Old whole-folder deploys from the author's Mac / a Windows PC (see Deploy)
├── deploy/                           nginx snippets that send vesopaepos.com /t/ /m/ /o/ to :5060, with README
├── LICENSE.md
├── seed_demo.js                      Realistic demo data for one office
├── schema_printer_names.sql          Loose migration (printer names)
├── assets/wallet/                    Pass artwork, served at /assets/wallet
├── backup/Backup_v1.0.0.sql          Old database dump (reference only)
├── node_modules/                     Generated by npm install; not in git
├── public/                           Back office SPA, no build step (vanilla JS)
│   ├── index.html, app.js, style.css The SPA shell and most pages
│   ├── dashboard.js, charts.js       Dashboard cards and charts
│   ├── screens.js, stock.js, permissions.js, loyalty_schemes.js, terminals.js, lan.js, print_drive.js
│   │                                 One page each
│   ├── devices_page.js               Devices page in 7 tabs (2026-12-07)
│   ├── readers.js                    Devices > Vesopa Readers: live log, pairing code, tests
│   ├── dinein.js, dinein_card.js     Menu editor and the printed table card
│   ├── assets/                       Logos, badges, fonts, loyalty/menu site art, QR Pay art
│   └── uploads/                      Uploaded images (venue data on the server)
├── schema/                           SQL migrations, one per feature (schema.sql base, then schema_*.sql;
│                                     all guarded, safe to re-run)
├── src/                              The server (CommonJS), grouped below
├── test/                             One test file per feature (node, node --test, browser tests); test/lib helpers
├── tool/                             Server-side tools (run on the box or by Back office - patch)
└── tools/                            build-vesopatest1.js, make-sample-passes.js, wallet_art/
```

### src/ by area (145 files)

| Area | Files |
| --- | --- |
| Entry, auth and plumbing | `server.js` (express app, mounts every router, till routes, `/ws`, `/api/reader/ws` upgrade), `auth.js` (JWTs, `requireAuth`, `requireTerminal`, admin service key), `assets.js` (hashed asset URLs), `mailer.js`, `not_found.js`, `qr.js` (QR encoder), `release-notes.js`, `activity.js` + `activity_log.js` (activity log), `training.js` |
| Sign-in with Vesopa | `vesopa_oidc.js`, `vesopa_idtoken.js`, `backoffice_auth.js`, `terminal_vesopa.js` (device commissioning), `dinein_auth.js`, `passwords.js`, `passkey_providers.js`, `vesopa_member_passkeys.js`, `privacy_provider.js` |
| Back office core | `backoffice.js` (products, customers, users, branding, till settings), `product_info.js`, `allergens.js`, `permissions.js`, `sites.js`, `till_sites.js`, `dashboard_layout.js`, `templates.js`, `demo_venue.js`, `admin.js`, `admin_holds.js`, `admin_overview.js`, `venue_backup.js` (nightly per-venue backups) |
| Till programming | `screens.js`, `screen_schedules.js`, `modifiers.js`, `fonts.js`, `denominations.js`, `programming.js` (tax, finalise keys, reasons, mix & match, vouchers, floor plan), `price_levels.js`, `imports.js`, `customer_import.js`, `staff_drinks.js` |
| Till API and terminals | `sales.js` (writing a sale), `terminals.js` (open bills, clerk sessions, time clock), `devices.js`, `till_seats.js`, `licences.js`, `entitlements.js`, `terminal_licences.js` (access keys, per-terminal settings), `device_health.js` (Fleet), `app_updates.js` (versions per venue), `lan.js` (local link), `display_link.js`, `display_adverts.js`, `receipt_pdf.js`, `receipt_status.js` |
| Kitchen and kiosk | `kitchen.js`, `kitchen_prints.js`, `express_kiosk.js`, `express_board.js`, `menu_core.js` |
| Vesopa Go | `tap.js` (Go/Tap API), `go_onboarding.js` (sign-up, Stripe Connect, Identity, trial), `go_options.js`, `go_modes.js`, `go_remote.js` (TV remote), `go_terminal.js`, `layout_ai.js` |
| Vesopa Reader | `vesopa_reader.js` (pairing, jobs, live link, back office), `reader_credentials.js` (member cards), `reader_staff.js` (staff cards, approvals), `reader_roles.js` (always-on roles), `reader_sun.js` (NTAG 424 DNA), `reader_stripe_test.js`, `reader_apple_pass.js` (membership cards in Apple Wallet), `reader_firmware.js` (updates over the Wi-Fi; the signed release is in `firmware/reader/`, not in git) |
| Payments | Dojo: `dojo_client.js`, `dojo.js` (webhooks), `dojo_settings.js`, `online_checkout.js`; Paymentsense: `connect_client.js`; Teya: `teya_client.js`, `teya.js`; Stripe: `stripe_client.js`, `stripe.js`; Barclaycard: `barclaycard_client.js`, `barclaycard.js`; `qr_pay.js` (QR Pay) |
| Gift cards, vouchers, loyalty points | `commerce.js`, `gift_integration.js` (Vesopa Gift), `cards.js` (swipe cards), `member_numbers.js`, `loyalty_schemes.js` |
| Wallet passes | `wallet.js`, `wallet_google.js`, `wallet_google_state.js`, `wallet_apple.js`, `wallet_apple_service.js`, `wallet_apple_webservice.js`, `wallet_apple_push.js`, `wallet_pages.js`, `wallet_log.js` |
| Loyalty apps and members' sites | `loyalty_app.js`, `loyalty_auth.js`, `loyalty_account.js`, `loyalty_social.js`, `loyalty_push.js`, `loyalty_email.js`, `loyalty_members_only.js`, `loyalty_host.js`, `loyalty_site.js`, `loyalty_privacy.js`, `loyalty_support.js`, `firebase_phone.js`, `venue_looks.js`, `member_web.js`, `member_web_views.js`, `member_web.css` |
| Memberships, events, gym, modules | `memberships.js`, `events.js`, `gym.js`, `modules.js` |
| Menus (QR ordering) | `dinein.js`, `dinein_pages.js`, `dinein_otp.js`, `menu_host.js`, `menu_site.js` |
| Reports and analytics | `reports.js`, `report_builders.js`, `report_builders_sales.js`, `report_builders_staff.js`, `report_builders_stock.js`, `report_schedules.js`, `analytics.js` |
| Stock | `stock.js`, `stock_effects.js` |
| Printing | `print_drive.js`, `ipp.js`, `profile_signing.js` |
| AI | `ai/vesopa_ai.js` (canonical DeepSeek client, synced to other services by `tool/sync-ai-client.sh`), `owner_ai.js`, `owner_ai_engine.js` |
| Microsoft Store client | `client.js`, `cli.js`, `apps.config.js` |
| Leftovers | `imports.js.bak-20260905-115105`, `programming.js.bak-143300` (old backups in git) |

### tool/

Run on the box or by the Back office - patch workflow (`run` input):
`kitchen-display-adverts.js` (+ `kitchen-adverts/`, `make_kitchen_adverts.py`),
`go-stripe-live.js`, `reader-code.js` (pairing code, printed encrypted to
`READER_CODE_KEY`), `venue_backup_now.js`, `check-deployed.js`,
`make-backoffice-admin.js`, `setup-partner-venue.js`, `seed-demo-loyalty.js`,
`express-demo-meals.js`, `gen-vapid-keys.js`, `mail-test.js`, `fetch_fonts.js`,
`add_brand_fonts.js`, `make-invite-art.js`, `invite/` (partner email drafts),
`local-stock-harness.js`, `barclaycard_m05_test.js`, `barclaycard_sandbox_test.js`,
`verify-*-live.js` (live checks), staging: `provision-staging.sh`,
`scrub-staging.sql`, `set-staging-password.js`.

## Build, run, test and deploy

There is no build step.

```bash
npm install
cp .env.example .env      # fill in DB_* and the rest
mysql -u root -p <db> < schema/schema.sql   # then the schema_*.sql files you need
npm start                 # node src/server.js, port 5060
npm test                  # every test listed in package.json
```

### Deploy routes (newest first; use these, not deploy.sh)

| Route | What it does |
| --- | --- |
| GitHub Actions **Back office - patch** ([.github/workflows/backoffice-patch.yml](../.github/workflows/backoffice-patch.yml)) | Copies named files under `vesopa_server` (or `vesopa_web` with target `website`). Each server file must be the git version from before the change, else it stops. Backs up, `node --check`, pm2 restart, `/health`, rolls back on failure. Inputs: target `staging`/`live`/`website`, `files`, `settings` (`google-wallet`, `apns-pontardawe`, `stripe-reader-test`), `run` (`kitchen-display-adverts`, `pontardawe-force-update`, `pontardawe-till-soft-update`, `pontardawe-soft-update`, `go-stripe-live`, `reader-code`). Live needs `deploy` typed. |
| GitHub Actions **Go - server** ([.github/workflows/go-server.yml](../.github/workflows/go-server.yml)) running [vesopa_go/tool/go_server.py](../vesopa_go/tool/go_server.py) | `check` / `staging` / `live`. Every file in `src/` and `public/` against git; older versions replaced, hand edits merged three-way (stops on conflict). Installs missing packages from package.json, backs up files, `.env` and both databases to `/home/vesopasoftware/backups/go-<stamp>/`, applies `schema_tap.sql`, `schema_go_licence.sql` and Auth's schema_028–030, restarts, checks `/health`, `/api/tap/config`, `/api/go/vesopa/enabled`. This is the route that can bring a drifted `server.js` into step. |
| `python tool/deploy_backoffice_files.py src/x.js public/app.js ...` | From a PC: named files only, backup, `node --check`, restart, `/health`. |
| `python tool/deploy_memberships.py --backoffice` ([RELEASING.md](../RELEASING.md) step 1) | Uploads all of `src` and `public` and the listed schema files. Avoid when other work is undeployed: it ships everything. |
| `deploy.sh` / `deploy.ps1` | Old whole-folder rsync with `--delete` from the author's Mac to the OLD box (root@3.72.113.21, `/home/vesopa/...`). Do not use from a clean checkout: it would delete git-ignored files on the server (Apple Wallet certificates, `AuthKey_*.p8`, `loyalty_web/`). |

Other workflows that touch this server: `go-recon.yml` (reads), and
`print-profile-cert.yml` (yearly Apple-signed printer profile certificate).
The till release scripts in [RELEASING.md](../RELEASING.md) may deploy the back
office first. Run deploys from PowerShell on the owner's PC; Git Bash uploads
have died part-way before (notes of 2026-10-25).

Server login for the PC tools: `.env.claude` / `.env.claude-tools` at the repo
root (gitignored). In GitHub: `VESOPA_SSH_PASSWORD` and the other secrets in the
"App Store Connect API" environment.

## Status (2026-12-08)

Live on backoffice.vesopaepos.com:

- Till API, back office, kitchen, displays, kiosk, menus, loyalty and members'
  sites, Wallet (Apple and Google), memberships, events, gym, stock, reports,
  printer drives, licences and Fleet.
- Card providers: Dojo (tills, Tap to Pay, online), Teya, Stripe (Go sign-up,
  Identity, Terminal; Kitchen on live Stripe), Barclaycard (Vesopa Kitchen only),
  Paymentsense Connect.
- 2026-11-25: Nicky's list deployed (table sync `changed_at`, Independent,
  rooms, terminals in reports, support logins), except `src/server.js`.
- 2026-11-30: Table Designer Rename room / Delete room live.
- 2026-12-07: Vesopa Reader relay, live link (wss, jobs in ~100 ms), back office
  Devices > Vesopa Readers.
- 2026-12-08: Reader Stripe test payments (own key `STRIPE_READER_TEST_KEY`),
  Devices page redesign (#123), and Reader modes phases 1–6 (member cards,
  loyalty by card, staff cards and approvals, roles, NTAG 424 secure tags,
  charge screen) deployed one phase per run; `/health` OK. Roles default to
  Till and secure tags need keys, so nothing changes for a venue until it sets
  them.

Known drift and traps:

- On 2026-11-25 the live `src/server.js` was an older version (36adc98f) than
  git, so Back office - patch refused it. Later reader work changed
  `server.js` (2026-12-07/08) and was reported live, so it may since have been
  brought in step (Go - server merges drift); not checked here. Run
  `go_server.py check` before any `server.js` deploy.
- `express-rate-limit` must be installed on the live box before the next Go
  server deploy (OWNER-REQUESTS.md, 2026-12-07; go_server.py installs packages
  declared in package.json).
- Go's Stripe routes are under `/api` (`/api/till/stripe/*`), not `/till/*`.
- `deploy.sh` and this README's old Setup section still name the old box and
  `schema.sql` at the top level; the base schema is `schema/schema.sql`.
- `.bak` files sit in `src/` in git.

## What's left

- [ ] **Go 1.2.74 server half not live:** deploy `src/go_onboarding.js` (no-card 14-day trial, trial reminders, `/api/go/onboarding/licence/trial`) before any 1.2.74+ store review needs it. Source: OWNER-REQUESTS.md, 2026-11-26. Waits on: owner (said "wait"). Built, not deployed. (Later Go builds such as 1.2.84 are out; whether this file went live with a later Go - server run was not checked.)
- [ ] **Vesopa AI for the owner** (`owner_ai.js`, `/api/admin/insights/*`): built and merged (#73), go live with Go - server live, then admin.vesopa.com - code. Source: OWNER-REQUESTS.md, 2026-11-21. Waits on: owner's go-ahead. Built, not confirmed deployed.
- [ ] **Full back-office deploy so `server.js` matches git**, then let the till's floor editor allow a table name used in another room, and add Rename/Delete room on the till's Lay out the room screen. Source: OWNER-REQUESTS.md, 2026-11-25 and 2026-11-30. Waits on: code + owner.
- [ ] **Install `express-rate-limit` on the live box** before the next Go server deploy. Source: OWNER-REQUESTS.md, 2026-12-07. Waits on: code (deploy run).
- [ ] **Roll the Stripe reader test key.** Source: OWNER-REQUESTS.md, 2026-12-08. Waits on: owner.
- [ ] **Vesopa Reader firmware 0.9.0** (needed for roles and secure tags) not flashed. Source: OWNER-REQUESTS.md, 2026-12-08. Waits on: owner's OK, then Naimur.
- [ ] **Reader firmware 0.6.2 bench test** pending. Source: OWNER-REQUESTS.md, 2026-12-08. Waits on: Naimur.
- [ ] **Real card payments on the Vesopa Reader**: ESP32 + PN532 cannot pass EMV/PCI, so a certified reader or partner is needed. Card-linked loyalty by Stripe fingerprint not built (optional). Source: OWNER-REQUESTS.md, 2026-12-08. Waits on: owner decision.
- [ ] **Google Wallet discoverable programmes**: Google refused; owner asks Google Wallet support to enable them for issuer Vesopa Software Ltd, then re-run Club site. Loughor customers class under Google's review. Source: OWNER-REQUESTS.md, 2026-11-19. Waits on: owner, Google.
- [ ] **Smart Tap (Google) and Apple Wallet NFC**: code in place (`APPLE_WALLET_NFC_KEY` off). Needs a Smart Tap key and Collector ID, Apple NFC pass certificates, and certified readers. Source: OWNER-REQUESTS.md, 2026-11-19. Waits on: owner, Google, Apple.
- [ ] **Loughor iOS Google sign-in sheet**: add an iOS Google client and `google_ios_client_id`. Source: OWNER-REQUESTS.md, 2026-11-19. Waits on: owner (Google Cloud).
- [ ] **Go does everything**: Vesopa admin's view across venues and the rest of the back office's screens in Go (reports done in 1.2.74). Source: OWNER-REQUESTS.md, 2026-11-26. Waits on: code.
- [ ] **Pontardawe till fixes not yet confirmed at the club**: gift card swipe redeem (1.16.62), receipt logo (1.16.63), lounge till idle freeze (1.16.60). Source: OWNER-REQUESTS.md, 2026-11-30 to 2026-12-04. Waits on: the club.
- [ ] **Open items from Pontardawe's 2026-10-26 list**: event option under membership won't take a price; manager changing prices in the back office; membership card 8-day wait; only the first modifier shows — each marked "not confirmed" or "partly". Source: docs/TASKS-2026-11-05.md. Waits on: club confirmation, code.
- [ ] **Bill-wide offer when splitting a table** (open in backlog). Source: docs/backlog-2026-09.md. Waits on: code.
- [ ] **Pontardawe self-update right in Fleet** ("How do I push the update down to the tills?"). Source: docs/TASKS-2026-11-05.md. Waits on: owner.
- [ ] **Per-terminal "View pending updates"** and the remaining Device centre pieces. Source: docs/PLAN-2026-11-04-stripe-tap-and-device-admin.md. Waits on: code.
- [ ] **Tap to Pay**: Apple publishing entitlement for Tap to Pay on iPhone never requested; Dojo must register `com.vesopa.go`. Source: OWNER-REQUESTS.md 2026-11-26, TASKS-2026-11-05.md. Waits on: owner, Apple, Dojo.
- [ ] **Live back-office Stripe webhook lists payment events only** (trial reminders use a 6-hourly sweep instead). Add `customer.subscription.trial_will_end` if wanted. Source: OWNER-REQUESTS.md, 2026-11-26. Waits on: owner (Stripe dashboard).
- [ ] **Tidy:** remove the `.bak` files from `src/`, retire `deploy.sh`/`deploy.ps1` or point them at the Cloud box. Source: this README, 2026-12-08. Waits on: code.

## Handover notes

The text below is the earlier README, kept as written. Note: `schema.sql` is now
`schema/schema.sql`, and the routes table lists only the first endpoints; see
"APIs and connections" above for the full map.

### Setup

```bash
npm install
cp .env.example .env      # then fill in DB_USER / DB_PASSWORD
mysql -u root -p vesopa_eposdb < schema.sql
npm start
```

`.env` is gitignored. Credentials are never hardcoded in source.

Node API + WebSocket push for the Vesopa till. Talks to the same
`vesopa_eposdb` MySQL database the existing PHP back office uses, so products
maintained in the back office are immediately sellable on the tills.

### Endpoints

| Method | Path                  | Purpose                                        |
| ------ | --------------------- | ---------------------------------------------- |
| GET    | `/health`             | Liveness check                                 |
| GET    | `/products`           | Catalogue pull; the till caches this locally   |
| POST   | `/orders`             | Submit a completed sale (idempotent)           |
| GET    | `/reports/end-of-day` | Takings for a date, split by tender            |
| WS     | `/ws`                 | Server→terminal push (kitchen, table status)   |
| POST   | `/api/webhooks/dojo/:env` | Dojo card events (`sandbox` \| `live`)     |

### Dojo webhooks

Dojo push payment-intent and terminal-session events here. This is not how a
sale completes — the till polls its own terminal session to a verdict, because
it needs the answer while the customer is still standing there. This is how the
back office learns what happened *after* the till stopped looking: a refund
raised in the Dojo portal, a reversal, a pre-authorisation captured the next
morning, or a sale whose result the till never saw because the tablet lost
Wi-Fi between "card presented" and "approved".

Subscribe in the Dojo developer portal, one subscription per environment:

```
https://backoffice.vesopaepos.com/api/webhooks/dojo/sandbox
https://backoffice.vesopaepos.com/api/webhooks/dojo/live
```

The environment is in the path because each subscription is issued its own
signing secret, and the handler has to know which secret to check *before* it
can trust anything in the payload. Put them in `.env` as
`DOJO_WEBHOOK_SECRET_SANDBOX` / `_LIVE`; leave one blank and that endpoint
fails closed with a 401 rather than accepting unverified events. The boot log
says which environments are configured.

Three properties that matter, in order of how badly they break:

- **Forgeries are rejected.** The URL is public and these events move money in
  the reporting. Every request is HMAC-SHA256 verified against the *raw* bytes
  — `JSON.stringify(req.body)` is a re-serialisation that agrees with what was
  sent only by luck, so `express.json`'s `verify` hook keeps the buffer.
  Dojo's digest is uppercase hex joined with hyphens (`sha256=4B-49-F8-…`);
  both that and plain hex verify.
- **Duplicates do nothing.** Delivery is at-least-once with up to 12 retries,
  so a repeat is routine. `dojo_webhook_events` has Dojo's own event id as its
  PRIMARY KEY and `INSERT IGNORE` is the whole de-duplication strategy.
- **It answers fast.** Anything that is not 2xx is a retry, so the handler
  verifies, writes, and returns. A genuine server-side failure returns 5xx *so
  that* Dojo retries; an event for a payment we have never seen is recorded as
  unmatched and acknowledged, because retrying will not make it match.

Events are tied to a sale through `epos_payments.reference`, which holds the
`paymentIntentId` the till used. Run `schema_dojo.sql` (or `deploy.sh
--schema`) to create the ledger table and the columns it reconciles into.

### Why sales go over HTTP, not the WebSocket

A till has to keep selling with no network. Sales are written to the
terminal's local SQLite first and queued in an outbox, then pushed over plain
HTTP — a request that can fail, be retried, and survive the app being killed
mid-flight. A dropped socket loses in-flight frames and an offline terminal has
no socket at all, so the socket is used only for what it is genuinely good at:
the server pushing to us.

`POST /orders` is idempotent on the order UUID minted by the till. A terminal
retrying after a dropped connection re-sends the same id and gets `409
duplicate` instead of booking the sale twice.
