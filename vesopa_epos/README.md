# Vesopa EPOS (Windows till)

Vesopa EPOS is the point-of-sale till that bar, restaurant and club staff use at
the counter. It is a Flutter app built for Windows touch-screen tills. It rings
up sales, keeps tables and open bills, takes cash and card payments (Dojo /
Paymentsense Connect, Teya, Barclaycard, or a Vesopa Go phone used as a card
terminal), prints receipts and kitchen tickets, and works offline. Current
version: **1.16.63** (`pubspec.yaml` `version: 1.16.63+117`, `msix_version:
1.16.63.0`, `appVersion` in `lib/config/constants.dart`). It is shipped two ways:
the Microsoft Store (Store ID `9PDMNJXNFZCW`, package identity
`MeirionDavies.Vesopa`, display name `VESOPA`, publisher `Vesopa EPOS Ltd`) and
an EXE installer on https://admin.vesopa.com/downloads. Deep-link schemes:
`vesopa:` and `com.vesopa.epos:`; command alias `vesopa`. The live venue using it
is Pontardawe RFC (office 35); The Vesopa Kitchen is the test venue.

## How it fits with the other Vesopa apps

- **Back office server** (`vesopa_server/`, live at
  https://backoffice.vesopaepos.com): the till's only API. Products, staff,
  prices, tables, card settings, licences and per-terminal settings come from
  it; sales, payments, Z reports, refunds, wastage and health reports go to it.
  It pushes changes over its WebSocket (`/ws`).
- **Customer display** (`vesopa_epos_display/`): the till publishes the basket
  and card status to it. Same PC: a local WebSocket on 127.0.0.1 (port written
  to `link.json`) plus a basket file as fallback. Other PC: relayed by the back
  office (`src/display_link.js`). See `lib/data/customer_display.dart` and
  `lib/data/display_link.dart`.
- **Kitchen screen** (`vesopa_epos_kitchen/`): the till fires tickets to the
  server (`/till/kitchen/...`); stations set to Screen or Both show them on the
  kitchen app. The till can also drive a kitchen screen remotely
  (`lib/data/kitchen_remote.dart`).
- **Other tills, kitchen screens and displays on the same network**: the Vesopa
  Local Link (UDP 47820 discovery, TCP 47821 link), with a main till and
  automatic takeover. See [docs/LOCAL_LINK_PLAN.md](../docs/LOCAL_LINK_PLAN.md).
- **Vesopa Go** (`vesopa_go/`): can share the venue's tables, can be used as
  this till's card terminal (`lib/payments/go_terminal_provider.dart`, server
  `src/go_terminal.js`), and its kitchen tickets for printer stations are
  printed by a till (`lib/data/kitchen_print_queue.dart`, server
  `src/kitchen_prints.js`).
- **Vesopa Express kiosk and the online menu (dine-in)**: their orders show on
  the till (`lib/data/express_orders.dart`, `lib/data/dinein_orders.dart`).
- **auth.vesopa.com**: "Continue with Vesopa" to commission a till.
- **admin.vesopa.com**: Downloads (installers), Versions (which version each
  venue should run), Fleet (device health). The till asks the back office on
  its licence check whether to update.

## APIs and connections

Base URL: `Api.base` in `lib/config/constants.dart`. Live:
`https://backoffice.vesopaepos.com` (also the WebSocket `wss://backoffice.vesopaepos.com/ws`).
Local development: `http://localhost:5060` (`--dart-define=USE_LIVE_SERVER=false`;
`API_HOST`, `API_BASE`, `WS_URL` override it).

### Endpoints the till calls on the back office

| Purpose | Endpoints | Where in the code |
| --- | --- | --- |
| Sign-in and licensing | `POST /api/login`, `/api/vesopa/confirm`, `/api/terminal/license` (venue code + terminal number + access key), `/api/terminal/vesopa/commission`, `/api/terminal/vesopa/commission/site`, `/api/terminal/vesopa/enabled`, `/api/terminal/relicense` (by hardware fingerprint), `/api/licence/state`, `/till/seat`, `/till/seat/release`, `/till/demo/token` | `lib/data/session_controller.dart`, `auth_service.dart`, `terminal_relicense.dart`, `licence.dart`, `till_seat.dart` |
| Per-terminal settings | `/api/device/terminal`, `/api/device/terminal/settings`, `/api/device/terminal/claim`, `/api/device/terminals`, `/api/go/terminals` | `lib/data/terminal_sync.dart`, `terminal_number.dart` |
| Catalogue and staff | `/till/products`, `/till/departments`, `/till/deals`, `/till/denominations`, `/till/staff`, `/api/till/staff`, `/api/till/screens`, `/api/till/modifiers`, `/api/till/fonts`, `/api/till/font`, `/api/allergens`, `/till/modules`, `/till/permission`, `/api/branding/public`, `/api/promotions/public` | `lib/data/sync_service.dart`, `screens.dart`, `modifiers.dart`, `fonts.dart`, `till_permissions.dart` |
| Sales and money | `/till/orders`, `/till/void`, `/till/voids`, `/till/wastage`, `/till/events` (refunds, no-sales, paid out), `/till/receipts`, `/till/clock`, `/till/clerk`, `/api/tender` | `lib/data/order_repository.dart`, `receipt_repository.dart`, `refund_ledger.dart` |
| Tables and open bills | `/till/floor`, `/till/floor/tables`, `/till/floor/rooms/:id`, `/till/open` | `lib/data/floor_repository.dart`, `bill_sync.dart`, `table_repository.dart` |
| Kitchen | `/till/kitchen/tickets`, `/till/kitchen/tickets/:id/bump`, `.../recall`, `.../rush`, `/till/kitchen/board`, `/till/kitchen/modes`, `/till/kitchen/display`, `/till/kitchen/view`, `/till/kitchen/print` (print queue for Go tickets) | `lib/data/kitchen_screens.dart`, `kitchen_remote.dart`, `kitchen_print_queue.dart` |
| Customers, loyalty, gift cards, vouchers | `/till/customers`, `/api/loyalty/customer`, `/api/loyalty/search`, `/api/loyalty/points`, `/api/loyalty/card`, `/api/loyalty/renew`, `/api/loyalty/public`, `/api/loyalty/schemes/public`, `/api/gift...`, `/api/vouchers/validate`, `/api/vouchers/redeem`, `/api/deposits/lookup`, `/api/deposits/redeem`, `/till/cards/settings`, `/till/cards/issue`, `/till/cards/assign`, `/till/wallet/passes` | `lib/data/customer_repository.dart`, `loyalty_repository.dart`, `card_repository.dart`, `gift_top_up.dart`, `wallet_passes.dart` |
| Memberships, events, gym, classes | `/till/memberships/plans`, `/till/memberships/members`, `/till/events/checkin`, `/till/gym/members`, `/till/gym/swipe`, `/till/gym/settings`, `/till/gym/board`, `/till/classes/sessions...` | `lib/data/memberships_api.dart`, `membership.dart`, `events_api.dart`, `gym.dart` |
| Stock | `/stock/products`, `/stock/docs`, `/stock/suppliers`, `/stock/pack`, `/stock/sold`, `/stock/availability`, `/stock/recipes/:plu` | `lib/data/stock_api.dart` |
| Kiosk and online orders | `/till/express/orders`, `/till/express/print`, `/till/dinein/orders`, `/till/dinein/settings` | `lib/data/express_orders.dart`, `dinein_orders.dart` |
| Card payments through the server | `/api/till/dojo`, `/api/till/card`, `/api/tap/config` (provider per device, split options), `/api/till/teya/config`, `/api/till/teya/payments`, `/api/till/teya/refunds`, `/api/till/teya/terminal`, `/api/till/barclaycard/config`, `/api/till/barclaycard/payments`, `/api/till/barclaycard/refunds`, `/api/go/terminal/pay`, `/api/go/terminal/requests/:id` | `lib/payments/dojo_office_sync.dart`, `teya_provider.dart`, `barclaycard_provider.dart`, `go_terminal_provider.dart`, `lib/data/split_options.dart` |
| Devices, health, logs | `/till/devices`, `/till/devices/:id/offline`, `/till/health` (every 10 min), `/till/error`, `/health`, `POST /activity/v1/events` | `lib/data/device_registry.dart`, `hardware.dart`, `activity_log.dart` |
| Local link support | `/api/lan/key`, `/api/lan/main-till`, `/api/lan/devices`, `/api/lan/report`, `/api/lan/conflicts`, `/api/lan/commands`, `/api/lan/snapshot` | `lib/data/lan/lan_service.dart`, `offline_ledger.dart` |
| Printer drives | `/api/device/print-drives`, `/api/device/print-jobs`, `/api/device/print-jobs/local`, `/api/device/print-jobs/:id/file`, `/api/device/print-jobs/:id/status` (the till is the connector for its online printer drives) | `lib/printing/print_drive_connector.dart` |
| Push | `wss://backoffice.vesopaepos.com/ws` | `lib/data/sync_service.dart`, `display_link.dart` |

Authentication: the till token from sign-in or licensing is sent as
`Authorization: Bearer <token>`, with `X-Vesopa-Device-Id`,
`X-Vesopa-Device-Name`, `X-Vesopa-App-Version`, `X-Vesopa-Install`,
`X-Vesopa-Store-Check`, `X-Vesopa-Staff` and `X-Vesopa-Offline-Id` headers where
needed. Till tokens last 10 years. The token is kept in the till's local
preferences, never in source.

### Other servers and services

| Service | Host / port | Direction | Authentication | Code |
| --- | --- | --- | --- | --- |
| Vesopa sign-in | https://auth.vesopa.com (`/oauth/authorize`, `/oauth/token`) | till to auth, browser loopback redirect on 127.0.0.1 | OAuth with PKCE, public client (no secret in the app) | `lib/data/vesopa_sso.dart` |
| Dojo (online API) | https://api.dojo.tech | till to Dojo | venue's Dojo key from the back office card settings (`dojo_office_sync.dart`); never in source | `lib/payments/dojo_config.dart`, `dojo_desktop.dart` |
| Paymentsense Connect (Dojo pay-at-counter) | `https://<account>.connect.paymentsense.cloud` (`/pac/terminals`, JSON-RPC WebSocket) | till to Connect | venue's Connect key plus `Software-House-Id` and `Installer-Id` headers, from back office card settings | `lib/payments/connect_pac.dart`, `connect_ws.dart` |
| Teya | Teya's Windows ePOS SDK app on the same PC; cloud calls go through the back office | till to SDK app; till to back office to Teya | Teya store credentials are kept on the server only; the merchant signs in on Teya's own screens | `lib/payments/teya_sdk.dart`, `teya_sdk_provider.dart`, `teya_provider.dart` |
| Barclaycard Smartpay Fuse | through the back office (payment page on the customer's phone) | till to back office to CyberSource | server-side keys only | `lib/payments/barclaycard_provider.dart` |
| Vesopa Go card terminal | through the back office (`src/go_terminal.js`) | till to server to the chosen phone | till token | `lib/payments/go_terminal_provider.dart` |
| Local Link | UDP 47820 (discovery), TCP 47821 (link), firewall rule "Vesopa local link" | till to till / kitchen / display | venue link key from `/api/lan/key`, encrypted | `lib/data/lan/` |
| Customer display on the same PC | 127.0.0.1, port in `link.json`; basket file | till to display | local only | `lib/data/display_link.dart`, `customer_display.dart` |
| IPP printing on the venue Wi-Fi | port 8631, mDNS (Bonjour) announce; firewall rule "Vesopa printing" | phones to till | per-drive switch, off by default | `lib/printing/ipp_server.dart`, `mdns_responder.dart` |
| Network helper service | named pipe `\\.\pipe\vesopa-nethelper` (service `VesopaNetHelper`) | till to local service | whitelisted commands only | `windows/nethelper/nethelper.cpp`, `lib/data/hardware.dart` |
| Updates | installer URL given by the back office (files on admin.vesopa.com); Microsoft Store update service for Store copies | till downloads | SHA-256 check before install | `lib/data/app_update.dart`, `windows/runner/store_update.cpp` |
| Microsoft Store | https://apps.microsoft.com/detail/9PDMNJXNFZCW | link only | none | `lib/ui/about_page.dart` |

## Windows notifications

The till raises Windows' own notifications (the toasts in the corner and the
notification centre), so news reaches somebody who has another program in front
of the till. Windows only; on Android and macOS the feature does nothing.

- **What:** new orders from a table's QR code, Vesopa Go or a kiosk (beside the
  card that slides in, `lib/ui/dinein_toasts.dart`); refunds and voids rung on
  **other** tills; and, only if turned on, sales on other tills ("£4.05 in",
  then "Card · Till 2 · T3"). Never this till's own sale or refund. Wording as
  the back office's phone notifications (`vesopa_server/src/bo_push.js`).
- **From:** the till's existing socket to `/ws` (`SyncService.messages`):
  `order.created` (`id`, `terminal`, `total_minor`, `table_number`,
  `methods`), `till.refund` (`id`, `terminal`, `amount_minor`), and
  `till.void` (`id`, `terminal`, `amount_minor`, `reason`) once the server
  sends it. The money fields (`total_minor`, `table_number`, `methods`;
  refund `id`, `amount_minor`) come only to a socket that subscribed with the
  till's terminal token (`{"type":"subscribe","office":…,"token":…}`, sent by
  `SyncService._subscribe`). Without them the toast says "New sale" or
  "Refund" and where, with no figure.
- **Not a buzz per sale:** sales at most one a minute (the rest added up,
  silent); refunds in a 20 second burst become one; voids under £1 are grouped
  per till for ten minutes, as the back office does. Focus Assist / Do not
  disturb is Windows' own and holds them back by itself.
- **Settings:** on the till, Settings › Windows notifications: on/off, New
  orders, Refunds and voids, Sales. Kept on the machine (shared preferences,
  `till.win_notify_*`). Defaults: orders and refunds on, sales off. The back
  office's notification switches still win (`lib/data/notifications.dart`).
- **Clicking one** brings the till to the front. In the Store package this is
  the `toast_activator` in `pubspec.yaml`'s `msix_config`, whose `clsid` must
  equal `AppNotifications.toastActivatorGuid`. Outside the package (installer
  build, `flutter run`) the till registers the AUMID `Vesopa.EPOS.Till`
  itself. Neither may ever change: Windows keeps the venue's "allow
  notifications" choice against them.
- **Package:** `flutter_local_notifications_windows` (the Windows half of
  flutter_local_notifications), which uses the Store package's identity when
  it has one. Code: `lib/data/notifications.dart`,
  `lib/data/till_activity_toasts.dart`, tests in
  `test/till_activity_toasts_test.dart`.

## Structure

Generated folders are not described: `build/` (build output, including
`build/store/vesopa-epos-store.msix` and `build/symbols`), `.dart_tool/`,
`windows/flutter/ephemeral/`.

```
vesopa_epos/
  pubspec.yaml            version, dependencies, msix_config (Store identity), launcher icons
  dart_test.yaml          test tags: `live` (real Dojo sandbox) and `golden` (macOS screenshots)
  analysis_options.yaml   lints
  LICENSE.md              licence text
  keyseposapp.crt/.csr    old certificate and signing request from the sideload days (no private key here)
  lib/
    main.dart             start-up, providers, keyboard insets, update/repair checks, app shell
    config/constants.dart server switch (live or local), API base, appVersion, brand values
    data/                 everything that is not drawing:
                          sessions and licensing (session_controller, auth_service, licence*, terminal_*),
                          sales, tenders and splits (order_repository, tender_engine, split_*, bill_*),
                          tables (table_repository, floor_repository, bill_sync, table_names),
                          kitchen (kitchen_printing, kitchen_screens, kitchen_print_queue, kitchen_remote),
                          customers, loyalty, gift cards, memberships, gym, events, stock, staff drinks,
                          customer display link, device registry, hardware report, app update, activity log
    data/lan/             Vesopa Local Link: discovery, link, offline ledger and money, menu from the main till
                          (edited here, copied to kitchen and display by tool/sync_lan_link.py)
    data/local/           Drift (SQLite) database schema and generated code (database.g.dart is generated)
    payments/             card providers: Dojo / Connect (connect_pac, connect_ws, dojo_*), Teya (teya_*),
                          Barclaycard, Vesopa Go terminal, card event log
    printing/             ESC/POS receipt builder, Windows printing, print targets and categories,
                          printer drive connector, IPP server and mDNS responder
    ui/                   every page and dialog: sale, payment, tables, floor editor, split bill,
                          receipts, refunds, reports, stock, products, settings, printers, hardware,
                          card machine pages, idle screen, sign-in, staff, memberships, gym
    ui/widgets/           sale-screen parts: basket, live receipt, programmed grid and bar,
                          on-screen keyboard dock, tender panel, top bar, nav rail
  test/                   about 125 unit and widget tests (flutter test); goldens/ and failures/ hold
                          golden images and their diff output
  test_live/              Dojo sandbox tests against real readers (needs DOJO_API_KEY define)
  integration_test/       sign-in, floor editor, customer display hold (run on a Windows device)
  store_shots/            keyboard screenshot test and its pictures for the Store
  tool/                   build-store-msix.ps1 (Store package with fixed taskbar icon), till-updates.ps1
                          (turn Store auto-updates off on a till), printer_probe.dart, inspect_db.dart,
                          icon tools, new-signing-cert.ps1, README-signing.md (old sideload notes)
  docs/                   release notes 1.1.0 to 1.6.6, Store listings, screen-programming.md,
                          Dojo pack notes, store-screenshots-1.6.4/, order plan
  assets/                 brand images, Open Sans fonts, the .ico
  windows/
    runner/               Win32 host: window, hardware.cpp (network and hardware channel),
                          store_update.cpp (Store updates), main.cpp
    launcher/             vesopa_start.exe: checks every shipped file and repairs from the local installer copy
    nethelper/            VesopaNetHelper service for admin-only network changes
    installer/            vesopa_epos.iss (older Inno Setup script; releases use installer/vesopa-app.iss at the repo root)
  android/, ios/, macos/  platform folders kept from the Flutter template; the product ships on Windows only
```

## Build, run, test and release

```bash
cd vesopa_epos
flutter pub get
flutter run -d windows                                     # against the live server
flutter run -d windows --dart-define=USE_LIVE_SERVER=false # against localhost:5060
flutter test                                               # unit and widget tests (test/ only)
flutter test --tags golden --update-goldens                # goldens, on the machine that owns them
flutter test test_live --dart-define=DOJO_API_KEY=...      # Dojo sandbox, real readers
dart run build_runner build                                # after changing the Drift schema
dart run msix:create                                       # Store package (store: true) in build/store/
```

Release steps (see [RELEASING.md](../RELEASING.md)):

1. Raise the version in `pubspec.yaml` (`version:` and `msix_version:`) and
   `appVersion` in `lib/config/constants.dart`. The workflow refuses a mismatch.
2. Write `ms-store-submission-client/notes-<msix_version>-epos.txt` (the Store's
   "What's new").
3. Run GitHub Actions > **Windows - till release**
   ([.github/workflows/windows-till-release.yml](../.github/workflows/windows-till-release.yml)),
   app `till`. It builds, signs with Azure Trusted Signing, makes the Inno Setup
   installer and the Store MSIX, sends the MSIX to the Store and puts the
   installer on admin.vesopa.com/downloads. Inputs: `store`, `admin`,
   `publish_mode`, `sign` (untick only with the owner's say-so), `admin_notes`.
4. Local alternative: `tool/build-installers.ps1 -Apps till -Publish` (add
   `-NoSign` for an unsigned build), then hand-upload
   `build/store/vesopa-epos-store.msix` in Partner Center.
5. Venues update only when the owner says so:
   `python tool/update_venue_versions.py --only till` pins a venue's tills to
   the newest installer; each till asks "Update now" or "On next start".

Before uploading an MSIX, unzip its `AppxManifest.xml` and check that Version is
the release and Publisher is `CN=3AD172E6-2CBA-4B09-AD50-B52C88D57FB3`.

## Status

- **1.16.63** (2026-12-04): receipt logo printed as GS v 0 raster, no more
  strip of symbols on reprints. Built locally, unsigned installer on admin
  Downloads, MSIX built for hand upload, Pontardawe tills soft-updated.
- **1.16.62** (2026-12-02): a gift card swiped into the Gift Card payment box
  is taken. Unsigned on admin, Pontardawe soft-updated.
- **1.16.61** (2026-12-02): reprints from Receipts go straight to the receipt
  printer. Unsigned on admin, Pontardawe soft-updated.
- **1.16.60** (2026-11-30): idle till never covered, screens kept awake, stray
  touch warning, VC++ runtime bundled. Unsigned on admin, Pontardawe soft-updated.
- **1.16.59** (2026-11-25): keyboard on every field, gift card receipts, table
  sync fix, Independent mode, tables by room.
- **1.16.56 to 1.16.58** (2026-11-20 to 2026-11-23): iPad-style keyboard,
  split bill fixes, Dojo Connect link reconnects.
- Earlier: Local Link (1.16.33, 2026-10-27), licensing by access key (1.16.41,
  2026-11-05), master and slave tills with All tills X/Z (1.16.53, 2026-11-15),
  Newbridge-style split bill (1.16.49, 2026-11-07), Vesopa Go card terminal
  (1.16.55, 2026-11-16).
- The last versions to reach the Store by API were before 1.16.56; since then
  every Store upload failed on sign-in (see What's left).

## What's left

- [ ] Fix the Microsoft Entra app "Vesopa" (client 335a71ee…), which is set to Microsoft Account users only (AADSTS9002346). Until then no build can be signed and the Store API upload fails. Source: OWNER-REQUESTS.md, 2026-11-30 and 2026-12-03. Waits on: owner (Microsoft Entra).
- [ ] Upload `build/store/vesopa-epos-store.msix` 1.16.63.0 to Partner Center by hand. Source: OWNER-REQUESTS.md, 2026-12-04. Waits on: owner. Not verified whether earlier hand uploads (1.16.60, 1.16.62) were made.
- [ ] Re-release signed builds (and through the Store step of Windows - till release) once signing works. Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: owner, then code.
- [ ] 1.16.63 receipt logo: not yet seen on Pontardawe's printer. Source: OWNER-REQUESTS.md, 2026-12-04. Waits on: club (Pontardawe RFC). Released, not tested on site.
- [ ] 1.16.62 gift card redeem by swipe: not yet tried with a real card at the club. Source: OWNER-REQUESTS.md, 2026-12-02. Waits on: club. Released, not tested on site.
- [ ] 1.16.60 lounge till "freezing" behind the idle screen (stray touches to the customer display): not yet tried on the lounge till. Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: club. Released, not tested on site.
- [ ] 1.16.59 keyboard on Settings and custom text: check against Nicky's video, still to come. Source: OWNER-REQUESTS.md, 2026-11-24. Waits on: club (Nicky).
- [ ] Rename room and Delete room on the till's Lay out the room screen, after a full back office deploy. Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: owner (full deploy), then code.
- [ ] Full back office deploy (live `src/server.js` is older than git). Until then the till's floor editor still refuses a table name used in another room. Source: OWNER-REQUESTS.md, 2026-11-25. Waits on: owner approval of the deploy.
- [ ] QR code per share on the till's split screen (needs the till to record QR payments onto the order). Go has it. Source: memory notes split-bill-newbridge-plan, 2026-11-07; code confirms no QR in `lib/ui/split_bill_sheet.dart`. Waits on: code.
- [ ] Local Link: a slave till printing through the main till's receipt printer. Source: [docs/LOCAL_LINK_PLAN.md](../docs/LOCAL_LINK_PLAN.md) ("Not done"), 2026-11-15. Waits on: code.
- [ ] Go kitchen tickets on the till's paper: retest at Pontardawe with a food item, and check a printer is bound to KP1 on the till. Source: memory notes go-kitchen-paper-printing, 2026-11-07. Waits on: club / owner. Built and released, not tested on site.
- [ ] Printer drives and AirPrint/Android discovery through the till: not tested on a real iPhone, Android phone or real paper. Source: memory notes terminal-licensing, 2026-11-06. Waits on: owner / club.
- [ ] Pontardawe manager's list (26 Oct): confirm a membership card is usable straight away (the 8-day wait); confirm only-the-first-modifier is solved; "event option under membership won't take a price" not confirmed fixed. Source: docs/TASKS-2026-11-05.md, 2026-11-05. Waits on: club / owner to confirm.
- [ ] `/till/floor` on the server has no authentication (anyone with a venue's office email can read its floor plan); still true in `vesopa_server/src/server.js`. Source: docs/backlog-2026-09.md, 2026-09. Waits on: code (server).
- [ ] `programmed_grid_golden_test.dart` was failing by 0.43% and left failing on purpose. Source: docs/backlog-2026-09.md, 2026-09. Not re-checked. Waits on: code.
- [ ] `tool/README-signing.md` still describes the old self-signed sideload MSIX; releases now use Azure Trusted Signing and the Store. Source: this README, 2026-12-08. Waits on: code (docs).

## Handover notes

- **Which server** is a build-time choice (`useLiveServer` in
  `lib/config/constants.dart`), never a setting, so a till cannot be pointed at
  the wrong server during a shift.
- **Store package traps**: `msix_config` must keep `store: true`, or a plain
  `dart run msix:create` makes a package signed with msix's test certificate,
  which Partner Center refuses (fixed 2026-12-03). If msix:create crashes on
  `runner\Release\Images`, clear the read-only flag on the folders and rerun;
  it can leave the old package behind.
- **Long paths**: build Windows installers from a short path; plugins can pass
  Windows' 260-character limit in a deep worktree.
- **Shared files**: `lib/data/lan/*`, `lib/data/terminal_sync.dart`,
  `lib/data/hardware.dart`, `lib/ui/hardware_page.dart`, `licence.dart`,
  `app_update.dart` and `activity_log.dart` are copied into the kitchen and
  display apps (`tool/sync_lan_link.py`, `tool/sync_terminal_settings.py`,
  `tool/sync_hardware.py`). Edit them here, then copy.
- **Venue updates** happen only when the owner asks; nothing installs overnight.
- **Payments**: Dojo, Teya and Barclaycard all stay. Connect refuses calls
  without an `Installer-Id` header (422). Pontardawe's live Dojo account is
  Paymentsense Connect (pay at counter only).
- Features asked for in the back office are expected on the till too, with the
  display and kiosk checked for knock-on changes.
