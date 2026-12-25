# Vesopa Go

Vesopa Go is the phone, tablet and TV app for Vesopa EPOS venues. Staff use it
to take orders and payments anywhere in the venue, at the counter or at the
table. The same app also runs as a Vesopa Kitchen screen, a customer display,
a card terminal for the tills, and a remote for the venue's TVs. It runs on
Android phones and tablets, Android TV, iPhone and iPad. Package and bundle
id: **`com.vesopa.go`** on both stores (App Store Apple ID 6827395109; Google
Play, with Android TV as a form factor of the same listing). Current version:
**1.2.84** (`pubspec.yaml`, `version: 1.2.84+1`). The folder also holds the
website **go.vesopa.com** (`web/site`), **passport.vesopa.com** (Vesopa
Passport, `web/passport`) and the firmware for the **Vesopa Reader**, an
ESP32 + PN532 NFC reader paired to a Go device (`vesopa_reader/`).

Vesopa Go is Vesopa EPOS Lite and Vesopa Tap merged into one app
(2026-10-27, commit af015d34). The old `vesopa_tap/` folder holds no source
any more: see [../vesopa_tap/README.md](../vesopa_tap/README.md).

Read [docs/GO_PLAN.md](docs/GO_PLAN.md) before working on Go: it has the
owner's rules (no store production release without consent, never delete live
data, restart the back office by name, the repo and its Actions logs are
public). Also read [../docs/OWNER-REQUESTS.md](../docs/OWNER-REQUESTS.md),
which holds every open request.

## How it fits with the other Vesopa apps

- **Back office (vesopa_server).** Go talks to the same back office as the
  Windows tills, at its own address `https://go.vesopaepos.com` (proxied to
  the back office, with `/ws` for live updates). A Go device is a terminal:
  it is commissioned like a till and reads the till's own endpoints
  (`/till/*`, `/api/till/*`), plus Go's own (`/api/tap/*`, `/api/go/*`).
  Server half: `vesopa_server/src/tap.js`, `terminal_vesopa.js`,
  `go_options.js`, `go_modes.js`, `go_onboarding.js`, `go_remote.js`,
  `go_terminal.js`, `qr_pay.js`, `stripe.js`, `teya.js`, `kitchen_prints.js`,
  `vesopa_reader.js`, `reader_credentials.js`, `reader_roles.js`,
  `reader_sun.js`, `reader_stripe_test.js`. The back office's **Vesopa Go**
  page sets Go's options, licences and device modes.
- **Windows till (vesopa_epos).** Go shares tables and open bills with the
  tills (cloud and the venue's local link), and prints and pays the same way.
  Some files are copied from the till by `tool/sync_go_shared.py` (for
  example `lib/data/screen_set.dart`, mix & match). Edit them in the till.
- **Kitchen (vesopa_epos_kitchen) and customer display
  (vesopa_epos_display).** Go's kitchen and display modes are ports of those
  apps. Copied files carry a header naming `tool/sync_go_modes.py` at the
  repo root. Edit them there, then run that script.
- **Vesopa Auth (auth.vesopa.com).** "Continue with Vesopa" sign-in. Go has
  its own client ("Vesopa Go", slug `vesopa-go`,
  `vesopa_auth/schema/schema_028_vesopa_go_client.sql`; Passport's return
  address in schema_030). The back office tells the app which client to use.
- **admin.vesopa.com.** Lists Go licences and devices (Fleet).
- **Vesopa Reader.** A Go device pairs one reader (one reader per till) over
  Bluetooth, then talks to it on the venue Wi-Fi or through the back office.
- **Club apps.** Go reads the members' cards of the club apps (Loughor RFC,
  Pontardawe RFC) by NFC or scan.

## APIs and connections

### Settings fixed at build time (`--dart-define`)

| Name | Default | What |
| --- | --- | --- |
| `VESOPA_API_BASE` | `https://go.vesopaepos.com` | The back office (`lib/config/constants.dart`) |
| `VESOPA_AUTH_ISSUER` | `https://auth.vesopa.com` | Vesopa sign-in |
| `IOS_TAP_TO_PAY` | false | Set by go-ios.yml only once Apple has granted the Tap to Pay entitlement |
| `GO_DEMO_ONLY` | false | The web demo (GitHub Pages): demo venue only, pretend payments |
| `GO_FIREBASE_IOS_API_KEY`, `GO_FIREBASE_IOS_APP_ID`, `GO_FIREBASE_SENDER_ID`, `GO_FIREBASE_PROJECT_ID` | empty | iPhone notifications: set by go-ios.yml from Firebase's GoogleService-Info.plist; empty means no notifications (see Notifications) |

### Back office endpoints Go calls (base `https://go.vesopaepos.com`)

All calls carry `Authorization: Bearer <terminal token>` (the device token from
commissioning, kept in secure storage). Kitchen mode uses its own kitchen
token from `/api/go/mode-token`. Taken from `lib/data/api.dart`,
`lib/kitchen/data/kitchen_api.dart`, `lib/payments/*`, `lib/remote/*`,
`lib/reader/*`.

| Purpose | Endpoints |
| --- | --- |
| Sign-in and commissioning | `/api/go/vesopa/enabled`, `/api/terminal/vesopa/enabled`, `/api/terminal/vesopa/commission` (+ `/site`, `/release-seat`), `/api/terminal/license`, `/api/vesopa/confirm`, `/api/device/link/start`, `/poll`, `/approve` |
| Sign-up of a new venue | `/api/tap/register`, `/api/go/onboarding` (+ `/business`, `/identity`, `/stripe`, `/licence`, `/licence/trial`, `/owner-pin`, `/skip`, `/unskip`) |
| Menu, staff, floor (the till's own feeds) | `/till/products`, `/api/till/modifiers`, `/api/till/screens`, `/till/staff`, `/till/floor`, `/till/floor/tables`, `/till/deals`, `/till/modules`, `/till/denominations`, `/till/error-reasons`, `/api/allergens`, `/api/branding/public`, `/api/till-settings/public` |
| Tables, sales, kitchen | `/till/open-bills`, `/till/orders`, `/till/voids`, `/till/wastage`, `/till/clock`, `/till/seat/release`, `/till/kitchen/tickets`, `/till/kitchen/board` |
| Customers, members, events | `/till/customers`, `/till/customers/:id/visits`, `/till/memberships/plans`, `/till/memberships/members`, `/till/events`, `/till/events/checkin`, `/api/tap/customers/:id`, `/api/loyalty/card`, `/api/loyalty/points` |
| Vouchers, gift cards, deposits | `/api/vouchers/validate`, `/api/vouchers/redeem`, `/api/gift-cards/lookup`, `/api/gift-cards/redeem`, `/api/deposits/lookup`, `/api/deposits/redeem` |
| Go's settings and device | `/api/tap/config` (options under `go`, licence), `/api/tap/device`, `/api/tap/terminals`, `/api/tap/layouts` (+ `/suggest`), `/api/tap/photos`, `/api/tap/staff-photos`, `/api/tap/menu-photo/:plu`, `/api/tap/uploads`, `/api/go/mode`, `/api/go/mode/change`, `/api/go/mode/report`, `/api/go/audit`, `/api/tap/client-log`, `/api/tap/client-error` |
| Reports | `/api/tap/today`, `/api/tap/reports/catalogue`, `/api/tap/reports/run` |
| Notifications | `/api/push/device`, `/api/push/device/remove` (server `bo_push.js`; see Notifications) |
| Dojo card machine (through the server) | `/api/tap/secret`, `/api/tap/payments` (+ `/:id`, `/signature`, `/cancel`, `/refund`, `/client-error`), `/api/tap/machine-refunds` (+ `/:id`, `/signature`, `/cancel`), `/api/tap/receipts` |
| QR Pay | `/api/tap/qr`, `/api/tap/qr/:id` (customer pays on Dojo's checkout at the venue's menu address, server `qr_pay.js`) |
| Stripe (Tap to Pay, readers, Google Pay) | `/api/till/stripe/config`, `/connection-token`, `/payments`, `/readers`, `/reader-payments`, `/google-pay` |
| Teya card machines | `/api/till/teya/config`, `/api/till/teya/payments`, `/api/till/teya/refunds` |
| Go as a card terminal for other devices | `/api/go/terminal/hello`, `/api/go/terminal/pay`, `/api/go/terminal/requests/:id`, `/api/go/terminals` |
| Kitchen mode | `/api/go/mode-token`, `/api/kitchen/login`, `/verify`, `/board`, `/tickets/:id`, `/profile` (+ `/branding`, `/screens`), `/dinein/orders`, `/api/kitchen/vesopa/enabled`, `/api/kitchen/vesopa/commission` |
| TVs and screens (remote) | `/api/go/screens`, `/api/go/screen/hello`, `/api/go/screen/keys` (TV polls every 1.5 s), `/api/go/screen/state` |
| Vesopa Reader | `/api/go/readers`, `/api/go/readers/pair`, `/api/go/readers/:id/...` (jobs, link, clock, approve, stripe-test), `/api/go/credentials` |
| Printing profiles | `/api/device/print-profile-link` |
| Live updates | WebSocket `wss://go.vesopaepos.com/ws` (office-scoped nudges: `open-bills.updated`, `kitchen.ticket`, `catalogue.updated`, `staff.updated`, `screens`, `floor.updated`, `till-settings`, `dojo-settings`); polling when the socket is down |

### On the venue's own network

| Port | What | Code |
| --- | --- | --- |
| UDP 47820 / TCP 47821 | Vesopa Local Link: find the main till, then a direct link to it (tables, bills, display) | `lib/data/lan/lan_link.dart`, `lan_service.dart` |
| TCP 47870 | A TV running Go serves remote keys on the Wi-Fi (a key per run) | `lib/remote/go_remote.dart` |
| Bonjour `_vesopago._tcp` | TVs and Vesopa Readers announce themselves (Android NsdManager, iOS NetServiceBrowser) | `lib/remote/nsd.dart`, `android/.../GoNsd.kt` |
| TCP 8787 | Vesopa Reader on the Wi-Fi, `POST /v1/secure`, AES-256-GCM keyed from the pairing key | `lib/reader/vesopa_reader.dart`, `reader_lan_crypto.dart` |
| Bluetooth LE | Vesopa Reader set-up (X25519 + AES-256-GCM per connection) | `lib/reader/reader_ble.dart`, `reader_ble_crypto.dart` |
| TCP 9100 | Receipt and kitchen printers (raw ESC/POS) | `lib/counter/ui/receipt_print.dart`, `printer_scan.dart`, `lib/kitchen/kitchen_printer.dart` |
| loopback `http://127.0.0.1:<port>` | Sign-in redirect (PKCE) | `lib/data/vesopa_sso.dart` |

### Other services

| Service | Host | Direction | How it authenticates | Where |
| --- | --- | --- | --- | --- |
| Vesopa Auth | auth.vesopa.com | Go opens the browser (OIDC, PKCE) | Client chosen by `/api/go/vesopa/enabled`; server `VESOPA_AUTH_GO_CLIENT_ID` | `lib/data/vesopa_sso.dart` |
| Account deletion | auth.vesopa.com/delete-account | link from Settings | Vesopa account | `lib/counter/ui/settings_page.dart` |
| go.vesopa.com | go.vesopa.com | QR links `vesopago://link?c=` and `https://go.vesopa.com/link/?c=`; `/install`; `/support` | none (public) | `lib/ui/deep_links.dart`, `web/site` |
| Stripe Terminal (Tap to Pay, readers) | Stripe | SDK on the phone; server makes connection tokens and intents | Server keys `STRIPE_SECRET_KEY` (and the live ones in the server `.env`); the phone holds none | `lib/payments/stripe_tap.dart`, `stripe_machines.dart` (`mek_stripe_terminal`) |
| Stripe Identity and Connect onboarding | Stripe | native sheets; server creates sessions (`GO_IDENTITY_FLOW`) | server-side keys | `packages/stripe_onboarding`, server `go_onboarding.js` |
| Google Pay | Google | Android only, token charged by the server through Stripe | `GOOGLE_PAY_ENV`, `GOOGLE_PAY_MERCHANT_ID` on the server | `lib/payments/google_pay.dart` |
| Dojo | Dojo | only through the server (card machines, QR Pay) | the venue's Dojo key on the server | `lib/payments/payment_service.dart` |
| Teya | Teya | only through the server | the venue's Teya link on the server | `lib/payments/teya_machine.dart` |
| Firebase Cloud Messaging | Google (project "vesopa"), through Apple's push service on iPhone | server sends, Go receives | server's FCM credential; the build carries public Firebase app ids; CI fetches them with `FIREBASE_SERVICE_ACCOUNT_JSON` | `lib/data/go_push.dart`, `lib/ui/push_notices.dart` |
| Google Play, App Store Connect | stores | GitHub Actions upload | `PLAY_SERVICE_ACCOUNT_JSON`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`, Android keystore secrets | `.github/workflows/go-android.yml`, `go-ios.yml`, `tool/testflight.py` |
| Vesopa Cloud box (go.vesopa.com, passport.vesopa.com, back-office deploy) | the Vesopa Cloud server | Actions over SSH | `VESOPA_SSH_PASSWORD` | `tool/go_site.py`, `tool/passport_site.py`, `tool/go_server.py` |
| Vesopa AI on go.vesopa.com (built, not live) | vesopasoftware.com/api/ai | the site's page posts to it | CORS lets only https://go.vesopa.com through | `web/site/js/ask.js` |

The Vesopa Reader's own connections (server `/api/reader/*`, `wss://…/api/reader/ws`)
are in [vesopa_reader/README.md](vesopa_reader/README.md).

## Notifications

The people who run a venue get phone notifications in Go (owner, 2026-12-11):
every sale ("£4.05 in"), refunds and voids, tills gone offline, new online and
kiosk orders, and the day's takings: the same messages the back office sends
by Web Push (`vesopa_server/src/bo_push.js`), here by Firebase Cloud Messaging.

- **Asked once, after sign-in.** Go asks for permission (Android 13+ and
  iPhone) the first time a clerk signs on, never on a cold start. A phone
  already signed in signs up again quietly at each start; signing out of the
  venue takes it off (`/api/push/device/remove`).
- **Open:** a snackbar, with Open when Go has the screen. **Tapped:** Sales
  for a sale, refund or void, Reports for the day's takings, the connection
  page for a till offline; anything else just opens Go. Only for a clerk
  signed on at the counter, so a notification never gets round the PIN.
- **Not on** a TV, the demo, the web build, or a build without Firebase.
- **Optional at build time.** Android: `android/app/build.gradle.kts` applies
  the Google Services plugin only when `android/app/google-services.json` is
  there. iPhone: Firebase starts only with the `GO_FIREBASE_*` defines, so no
  `GoogleService-Info.plist` is bundled. Both files are gitignored. Without
  them Go builds and runs as before, without notifications.
- **CI:** go-android.yml fetches `google-services.json` and go-ios.yml the
  iPhone app's settings from the "vesopa" Firebase project with
  `FIREBASE_SERVICE_ACCOUNT_JSON` (or `PLAY_SERVICE_ACCOUNT_JSON`), using
  `vesopa_loyalty/tool/firebase_android_app.py` and `firebase_ios_app.py`,
  which register `com.vesopa.go` there the first time. No key: a warning, and
  a build without notifications. `testflight.py prepare` switches Push
  Notifications on for the App ID; go-ios.yml drops `aps-environment` from
  the entitlements until Apple shows it on.
- **Once, by hand:** iPhone notifications need an APNs authentication key
  (.p8) uploaded in the Firebase console, Project settings > Cloud Messaging >
  Apple app configuration, for the app `com.vesopa.go`.

## Structure

```
vesopa_go/
  pubspec.yaml               name, version (1.2.84+1), dependencies
  venue.json                 name, app_id; "version" here is an old Play build floor (1.2.76)
  analysis_options.yaml
  lib/
    main.dart                start-up, theme, routes into the five phases
    config/constants.dart    API base, Auth issuer, IOS_TAP_TO_PAY, app version constant
    data/                    the app's state and its talk to the back office
      api.dart               every back-office call (commission, /till/*, /api/tap/*, /api/go/*)
      session.dart           the phases (welcome, setup, lock, selling), live bills, kitchen, tenders (Riverpod)
      models.dart            venue, clerk, menu, table, bill, tender (whole pence)
      bill_math.dart         splits and tips, exact to the penny
      payloads.dart          a bill as the till's open bill, kitchen ticket and sale
      outbox.dart            sales and tickets kept until the server takes them
      venue_data.dart        the venue's menu and floor in the till's shapes
      screen_set.dart        GENERATED from vesopa_epos (screen programming); edit in the till
      mix_match_engine.dart, mix_match_types.dart   the till's deals engine
      go_options.dart        Go's options from the back office (keys of server go_options.js)
      terminal_sync.dart     this terminal's own settings kept in the back office
      till_permissions.dart  what the signed-on clerk may do
      clerk_auth.dart        PIN, staff card, Face ID / fingerprint
      vesopa_sso.dart        Continue with Vesopa (PKCE, system browser)
      recent_venues.dart     venues this device has signed in to
      demo_venue.dart        "Try the demo" (debug builds and the web demo only)
      lan/                   Vesopa Local Link (lan_link.dart, lan_service.dart, lan_identify.dart)
    counter/                 the old EPOS Lite: selling at the counter
      data/                  day_report, journal (the day's sales on the device), lite_state, lite_demo
      ui/                    sell page, sale panel, pay page, till pay board, card pay screen, QR Pay,
                             split sheet, tender dialogs, receipts (view, print), reports, sales, cash,
                             printer scan, Dojo and Stripe checklists, intro tour, shell
    ui/                      shared widgets and the table-service pages
      pages/                 welcome, sign-in flow, onboarding, setup, clerk lock, tables, order, bill,
                             pay sheet, member sheet, cards, customers, events, memberships, card machine,
                             Stripe reader, connection check, floor editor, link a screen, more, ...
      theme.dart, accent.dart, appearance.dart, sounds.dart, tv.dart, go_frame.dart, layout_editor.dart, ...
    modes/                   EPOS / Kitchen / Customer display / Card terminal, chosen by the back office
    kitchen/                 Vesopa Kitchen screen mode (data copied from vesopa_epos_kitchen), kitchen printer
    display/                 customer display mode (data copied from vesopa_epos_display), display hub, adverts
    payments/                payment_service (Dojo machine, Stripe, Teya, demo), stripe_tap, stripe_machines,
                             teya_machine, google_pay, go_terminal (pay on another Go device)
    nfc/                     staff cards and members' cards by the device's NFC
    remote/                  phone as the TV remote: go_remote, remote_link, remote_page, nsd, voice commands
    reader/                  Vesopa Reader: vesopa_reader (jobs), reader_ble (set-up), reader_ble_crypto,
                             reader_lan_crypto, staff_tap (sign in, clock, manager approval), tap_to_earn
  vesopa_reader/             Vesopa Reader firmware (ESP32 + PN532), see its own README
    firmware/vesopa_reader/  Arduino sketch: vesopa_reader.ino, pn532.h, emv.h, ble_crypto.h, lan_crypto.h,
                             ws_link.h, certs.h
    test/                    emv_test.cpp (EMV parsing on a computer), ble_bench.py (checks a real reader)
  packages/stripe_onboarding/   plugin: Stripe Identity, Connect onboarding and card sheet, native (Android, iOS)
  android/                   Android app; MainActivity.kt (device info, TV, NFC, Android id), GoNsd.kt (Bonjour)
  ios/                       iOS app; Runner.entitlements, Info.plist (Bonjour services, NFC, camera)
  assets/                    brand/, marks/, sounds/ (add, approved, declined, ready, allergen)
  test/                      39 Flutter test files (bill maths, API paths, session, split, Stripe, Teya,
                             kitchen board, TV remote, voice commands, receipts, ...)
  store_shots/               iphone_sale_test.dart, tv_shots_test.dart: store pictures drawn by the app
  store/                     play.json, app_store.json, listing.md, play_console.md, what_to_test.json,
                             icons, feature graphic, TV banner, screenshots/, previews/, marketing/
  web/
    site/                    go.vesopa.com: home, get-started, signup, install, link, support, whats-new,
                             pricing and legal pages (privacy, terms, cookies, refund, ...), css/, js/, img/
    passport/                passport.vesopa.com: Vesopa Passport (verification and account opening, /flow/)
  tool/                      Python tools:
    go_server.py             back-office deploy for Go (check / staging / live), backs up first
    go_site.py, go_site_polish.py, passport_site.py   deploy go.vesopa.com and passport.vesopa.com
    assetlinks.py            go.vesopa.com/.well-known/assetlinks.json (Android app links)
    testflight.py            TestFlight groups, review contact, Beta App Review
    publish_install.py       put a build on go.vesopa.com/install with its version
    web_demo.py, share_index.html   the web demo for GitHub Pages
    sync_go_shared.py        copy shared files from the till (--check to compare)
    make_icons.py, make_feature_graphic.py, make_tv_banner.py, make_store_shots.py,
    make_android_film.py, make_ios_preview.py, make_site_media.py, make_site_sounds.py, make_sounds.py
  docs/                      GO_PLAN.md (rules, where things are), GO_PARITY_PLAN.md (till parity),
                             GO_1_2_BACKLOG.md, ONE_CODEBASE_PLAN.md, SIGNUP_TV_PAY_PLAN.md,
                             BRIEF.md and PLAN.md (Vesopa Tap's brief and plan), COUNTER_BRIEF.md,
                             COUNTER_README.md (EPOS Lite)
  TestingScreenshots/        empty
```

Generated, not in git: `build/`, `.dart_tool/`, `.flutter-plugins-dependencies`,
`tool/__pycache__/`.

## Build, run, test and release

```bash
cd vesopa_go
flutter pub get
flutter test
flutter run                                   # debug build: "Try the demo", PINs 1111, 2222, 3333
flutter run --dart-define=VESOPA_API_BASE=http://<your-pc>:5060   # against a local vesopa_server
python tool/sync_go_shared.py --check         # are the till's shared files in step?
```

Releases run only from GitHub Actions (owner's rule), and are pushed to main
through a pull request. Go is not in [../RELEASING.md](../RELEASING.md); the
workflows are:

| Workflow | What |
| --- | --- |
| `go-android.yml` "Android - Vesopa Go" | mode full / listing / build / promote / status; `track` (Go releases go to open testing `beta`); `part` all or tv (the TV bundle, version code 2,000,000 + build, goes to `tv:<track>`); `install_page` also puts the APK on go.vesopa.com/install |
| `go-ios.yml` "iOS - Vesopa Go" | build and TestFlight (team and "Closed testing", public link testflight.apple.com/join/zgg5YSn8); `listing_only`; `adhoc` (development build with Tap to Pay for registered iPhones); `devices_only`; `store_check`; `submit_review` (App Review, released by hand). Newest stable Xcode only |
| `go-server.yml` "Go - server" | `tool/go_server.py`: check / staging / live back-office deploy of Go's server half, with a backup first |
| `go-site.yml` "Go - site" | mode check / live; site both / go / passport |
| `go-build-check.yml` | analyze + Android and iOS debug builds on every pull request touching `vesopa_go/` |
| `vesopa-reader.yml` "Vesopa Reader - firmware" | compiles the firmware, runs the EMV test, keeps the `.bin` as an artifact |
| `go-tv-shots.yml` | TV screenshots for Play |
| `web-go-demo.yml` | the web demo on GitHub Pages |
| `go-shared-check.yml`, `go-recon.yml` | read-only checks (the till's code on phones; what the stores and the box hold) |

Owner's rules for releases: Go releases go to Play open testing (`beta`, and
`tv:beta`) and TestFlight. Never to App Store or Play production without the
owner's consent.

## Status

- 2026-10-27: Lite and Tap merged into Go; server half live (`go-server live`);
  go.vesopaepos.com live; first builds on Play internal testing and TestFlight.
- 2026-11-18: Dojo Tap to Pay SDK removed from the app (owner). Tap to Pay is
  now "Vesopa Tap to Pay" through Stripe Terminal.
- 2026-11-19: 1.2.72 on Play open testing and Android TV open testing;
  go.vesopa.com/install has Android and Android TV downloads.
- 2026-11-21: go.vesopa.com checked and updated (36 pages live).
- 2026-11-25: Play production holds 1.2.73 (75) and TV 2000075, sent to Google
  (2026-11-26: "In review"). App Store: never published (see What's left).
- 2026-11-26/27: 1.2.74 to 1.2.78: TV as kitchen screen, phone landscape till,
  Stripe Identity, Vesopa Passport, reports in Go, TV remote like Google TV,
  voice commands, Bonjour discovery, QR opens Go directly.
- 2026-12-07/08: Vesopa Reader. 1.2.79 (Reader Connect), 1.2.81 (encrypted
  Bluetooth set-up) and 1.2.82 (reader test payments in Stripe's sandbox) on
  Play open testing (phone and TV) and TestFlight (sent to Beta App Review).
  Reader modes phases 1 to 6 merged and the back office deployed live
  2026-12-08.
- 1.2.83 (reader modes in a store build) and 1.2.84 (Card never to a machine Go
  cannot use, Training key, sell on the reader in Stripe test mode) are on main.
  Whether they went to the stores is not recorded.

## What's left

- [ ] App Store: publish App Privacy in App Store Connect by hand (answers in `store/listing.md`), then run iOS - Vesopa Go with `submit_review`. Apple refused the submission until this is done. (OWNER-REQUESTS.md, 2026-11-25; waits on owner, then Apple)
- [ ] Find out who the App Store Connect Account Holder is (the owner's login cannot see Vesopa Go). (OWNER-REQUESTS.md, 2026-11-26; owner)
- [ ] Ask Apple for the Tap to Pay on iPhone **distribution** entitlement (never requested; only development was granted 2026-11-04). Until then store builds have no Tap to Pay on iPhone. (OWNER-REQUESTS.md, 2026-11-26; owner, then Apple)
- [ ] Google Play production: 1.2.73 was "In review" on 2026-11-26; current state not checked. Check Play Console > Publishing overview. (OWNER-REQUESTS.md, 2026-11-26; Google/owner)
- [ ] 1.2.74 store-review path: the trial-without-card sign-up needs `vesopa_server/src/go_onboarding.js` live **before** any production review; the owner said wait (no server deploy, no production 1.2.74). Later builds went to open testing only. Whether `go_onboarding.js` is live is not recorded. (OWNER-REQUESTS.md, 2026-11-26; owner)
- [ ] Paste the rewritten Play Console answers (data safety with location, ID check, payout bank; app access) from `store/play_console.md`. (OWNER-REQUESTS.md, 2026-11-26; owner)
- [ ] Release 1.2.83 and 1.2.84 to open testing and TestFlight, and deploy the server side of 1.2.84's "sell on the reader in Stripe test mode" (`reader_stripe_test.js`, `vesopa_reader.js`), if not done. Not recorded as released. (git log, 2026-12-08/09; code/owner) - unverified
- [ ] Vesopa Reader firmware 0.9.0 (artifact 16191237040): flash on the bench reader after the owner's OK. (OWNER-REQUESTS.md, 2026-12-08; owner)
- [ ] Vesopa Reader firmware 0.6.2 bench test still pending. (OWNER-REQUESTS.md, 2026-12-08; on the bench)
- [ ] Real card payments on the reader: an ESP32 + PN532 cannot pass EMV L1/L2 or PCI PTS. Needs a certified reader module or partner hardware; decision with the owner. (OWNER-REQUESTS.md, 2026-12-08; owner)
- [ ] Roll the `STRIPE_READER_TEST_KEY` sandbox key (OWNER-REQUESTS.md, 2026-12-08; owner)
- [ ] Card-linked loyalty by Stripe card fingerprint: optional, not built. (OWNER-REQUESTS.md, 2026-12-08; code)
- [ ] Give the bench developer (naimur655) write access to the repo, so the bench sketches (`feat/vesopa-terminal-pn532`) can be pushed. (OWNER-REQUESTS.md, 2026-12-07; owner)
- [ ] go.vesopa.com "Ask anything" AI: built (`web/site/js/ask.js`), waiting for the owner's OK; then vesopasoftware.com files (`go_site_ai.js`, `routes/ai.js`) and Go - site live. (OWNER-REQUESTS.md, 2026-11-26; owner)
- [ ] go.vesopa.com/ai still answered 200 on the live server on 2026-11-21 although Vesopa AI was removed from Go; goes away when the site branch goes live. (OWNER-REQUESTS.md, 2026-11-21; owner)
- [ ] go.vesopa.com/install: the iPhone file was still 1.2.61 (ad-hoc) on 2026-11-21. (OWNER-REQUESTS.md, 2026-11-21; code)
- [ ] go.vesopa.com: real screenshots of the till and the plans. (docs/GO_1_2_BACKLOG.md, 2026-10-28; code)
- [ ] "Go does everything": a Vesopa admin view across venues in Go, and the rest of the back office's screens (reports done in 1.2.74). (OWNER-REQUESTS.md, 2026-11-26; code)
- [ ] Tables live between devices: Go → Windows till table sync not instant (owner wants ≤50 ms); two devices on one table should see each other's changes at once. Per notes of 2026-10-30 and GO_1_2_BACKLOG.md; till 1.16.59 changed bill sync since, so recheck. (code)
- [ ] Go kitchen tickets on Pontardawe's kitchen printers: the fix is built (server queue live 2026-11-07, Go 1.2.52+), but not retested with food at the club. Per notes of 2026-11-07. (on site)
- [ ] Google Pay: production needs `GOOGLE_PAY_ENV=PRODUCTION` and the merchant id after Google approves; the Dojo gateway option needs a gateway merchant id from Dojo. Per notes of 2026-11-06. (Google, Dojo)
- [ ] AI layout suggestions (`/api/tap/layouts/suggest`): the owner adds `DEEPSEEK_API_KEY` to the server `.env`. Per notes of 2026-11-04. (owner)
- [ ] Apple multicast entitlement (`com.apple.developer.networking.multicast`) for UDP discovery on iOS; clerk passkeys in Vesopa Auth. (docs/GO_PARITY_PLAN.md, 2026-10-27; Apple / code) - not checked in code since
- [ ] Older backlog items not yet ticked: idle settings per kind of device, notifications and sounds checked on every device, on-device screen programming with lines and drafts, a licence per mode, the idle quick brightness button, ask Teya about a Tap to Pay SDK (owner approves the email). (docs/GO_1_2_BACKLOG.md, 2026-10-28; code/owner) - some may be done
- [ ] Older GO_PLAN items: whole-order note, device-to-customer hand-over flow, live Dojo machine status; GitHub Pages switched on by the owner for the web demo. (docs/GO_PLAN.md, 2026-10-27; code/owner) - not checked since
- [ ] Code: `goAppVersion` in `lib/config/constants.dart` says 1.2.80 while `pubspec.yaml` is 1.2.84 (the back office's device list shows the constant); `venue.json` "version" is 1.2.76. (code, 2026-12-08)

## Handover notes

These are kept from the earlier README and GO_PLAN.md.

- **Test venue:** The Vesopa Kitchen (office 9) is the only venue with Go
  seats; every other venue has none until offered. Store reviewers sign in
  there, or use Try the demo (PIN 1111) as the current review notes say. The
  login is typed into Play Console and App Store Connect by hand, never into
  this repo.
- **Licences:** licence kind `go`, opt-in per venue; a Go device commissions
  as `device_kind: go`; `go_licensed` comes in `/api/tap/config`.
- **Payments:** Go never touches card data. Cards are read by Stripe's
  certified SDK or by a card machine, and a bill is settled on the server's
  answer. The Card key sends only to a Stripe reader that takes
  server-driven payments (WisePOS E, S700/S710, simulated); others are greyed
  out. Vesopa Reader payments are **training/test payments only** (no money).
- **Pontardawe's Dojo machines are Paymentsense Connect** (`platform=connect`),
  handled by `vesopa_server/src/connect_client.js`.
- **Shared files:** `lib/data/screen_set.dart` and the kitchen/display data
  files are generated copies; edit the source app and run the sync tool.
- **Live server:** `go_server.py` backs up the back-office and Auth databases
  first, merges with hand edits on the live server, and stops on a conflict.
  Restart by name: `pm2 restart backoffice.vesopaepos.com`, never `all`.
- **Public repo:** print names, ids and counts only in Actions logs; never
  secrets, .env values, customer data or dumps.
- **App Review contact phone** is in `store/app_store.json` and
  `tool/testflight.py` (not the venue apps' `ASC_REVIEW_PHONE`).
- Older layout from the Tap README, still accurate in shape: `data/api.dart`
  is the back office; `data/outbox.dart` keeps sales and tickets until the
  server takes them; card payments are never taken offline.
