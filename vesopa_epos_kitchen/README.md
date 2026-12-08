# Vesopa Kitchen

Vesopa Kitchen is a Windows touch-screen app that hangs in a kitchen and shows
what has been ordered. It replaces, or sits beside, the thermal printer a
station would otherwise be routed to. Chefs bump tickets when done, recall
them, rush them, see counts of what to make, mark dishes sold out and pick up
QR (dine-in) orders. It is a Flutter app for Windows, full screen with no close
or minimise button. Current version: **1.7.24** (`pubspec.yaml`
`version: 1.7.24+37`, `msix_version: 1.7.24.0`, `kitchenAppVersion` in
`lib/config/constants.dart`). Shipped on the Microsoft Store (Store ID
`9P29NN3R5PGS`, https://apps.microsoft.com/detail/9P29NN3R5PGS, package identity
`MeirionDavies.VesopaEPOSKitchen`, display name "Vesopa Kitchen", publisher
`Vesopa EPOS Ltd`) and as an EXE installer on https://admin.vesopa.com/downloads.
Pontardawe RFC runs one (kitchen login user spelt `kicthen`, per notes of
2026-10-12).

```
 ☰            [ 3 Open ] [ Counts ] [ 35 Completed ]            🖨  ⚙  💬  ⏻
┌────────────────────────────┐ ┌────────────────────────────┐
│ Table #4      Order 60292:4│ │ Table #3      Order 60287:4│
│ Lounge               sophie│ │ Lounge                steff│
│ 19:38        Elapsed: 00:41│ │ 13:45        Elapsed: 06:52│
├────────────────────────────┤ ├────────────────────────────┤
│  1  The Front Row          │ │  1  Crispy Chicken Burger  │
│     Extra Sausage          │ │     no tomato, no garlic   │
│     No Toast               │ │  1  Kids Breakfast         │
├────────────────────────────┤ ├────────────────────────────┤
│   Details    │    ✓ Done   │ │   Details    │    ✓ Done   │
└────────────────────────────┘ └────────────────────────────┘
```

## How it fits with the other Vesopa apps

- **Vesopa EPOS till** (`vesopa_epos/`): rings the sale and fires tickets to the
  back office (`vesopa_epos/lib/data/kitchen_screens.dart` and
  `kitchen_printing.dart`). The till can also drive this screen: tab, size,
  touch on or off (`vesopa_epos/lib/data/kitchen_remote.dart`).
- **Back office** (https://backoffice.vesopaepos.com, server side
  `vesopa_server/src/kitchen.js`, `schema_kitchen.sql`,
  `schema_till_kitchen.sql`): holds the tickets, screens, stations, branding
  and the kitchen login. The board is fetched over HTTP; the WebSocket only
  says "go and look".
- **Vesopa Go**: its orders reach the board the same way; Go on Android TV can
  also be a kitchen screen.
- **Online menu / QR orders and the kiosk**: QR orders show in the dine-in
  strip; Sold out on the Stock tab takes a dish off the QR menu and kiosk.
- **Local Link**: joins the venue's link with the tills and displays (UDP
  47820, TCP 47821), so tickets keep flowing without internet.
- **auth.vesopa.com**: "Continue with Vesopa" to set a screen up.
- **admin.vesopa.com**: Versions and Downloads for updates.

## APIs and connections

Base URL: `Api.base` in `lib/config/constants.dart`. Live:
`https://backoffice.vesopaepos.com`, WebSocket `wss://backoffice.vesopaepos.com/ws`.
Local: `http://localhost:5060` (`--dart-define=USE_LIVE_SERVER=false`);
`API_HOST`, `API_BASE` and `WS_URL` override it.

| Purpose | Endpoints | Where in the code |
| --- | --- | --- |
| Sign-in and licensing | `/api/kitchen/login` (office email + kitchen login), `/api/kitchen/verify`, `/api/kitchen/vesopa/enabled`, `/api/kitchen/vesopa/commission`, `/api/vesopa/confirm` (Vesopa password on sign-out), `/api/terminal/license` (access key), `/api/licence/state` | `lib/data/kitchen_api.dart`, `kitchen_session.dart`, `licence.dart` |
| Board and tickets | `/api/kitchen/board?minutes=`, `/api/kitchen/tickets/:id/bump`, `.../recall`, `.../rush`, `/api/kitchen/tickets/:id/lines/:lineId` | `lib/data/kitchen_api.dart`, `ticket_board.dart` |
| Screen profiles and branding | `/api/kitchen/profile`, `/api/kitchen/profile/screens`, `/api/kitchen/profile/screens/:id`, `/api/kitchen/profile/branding`, `/api/till-settings/public?office=` | `lib/data/screen_profile.dart`, `kitchen_branding.dart` |
| QR (dine-in) orders | `/api/kitchen/dinein/orders?status=`, `/api/kitchen/dinein/orders/:id/:action`, `/api/kitchen/dinein/orders/:id/refund` | `lib/data/dinein_inbox.dart`, `dinein_orders.dart` |
| Stock | `/api/kitchen/stock/...`, `/api/allergens` | `lib/data/kitchen_stock.dart` |
| Per-terminal settings | `/api/device/terminal`, `/api/device/terminal/settings` | `lib/data/terminal_sync.dart` |
| Local link support | `/api/lan/key`, `/api/lan/main-till`, `/api/lan/devices`, `/api/lan/report`, `/api/lan/conflicts`, `/api/lan/commands`, `/health` | `lib/data/lan/lan_service.dart` |
| Activity log | `POST /activity/v1/events` | `lib/data/activity_log.dart` |
| Push | `wss://backoffice.vesopaepos.com/ws` (a routing hint only, not authenticated) | `lib/data/live_link.dart` |
| Health report | `POST /till/health` (code present, reporter not started in this app) | `lib/data/hardware.dart` |

Authentication: the kitchen token as `Authorization: Bearer <token>`, from the
kitchen login, Vesopa commission or access key. Since 2026-11-05 kitchen tokens
no longer expire at 90 days. Stored in local preferences only.

| Service | Host / port | Direction | Authentication | Code |
| --- | --- | --- | --- | --- |
| Local Link | UDP 47820 (discovery), TCP 47821 (link) | kitchen to tills and displays | venue link key from `/api/lan/key`, encrypted | `lib/data/lan/` |
| Vesopa sign-in | https://auth.vesopa.com (`/oauth/authorize`, `/oauth/token`) | kitchen to auth, loopback redirect on 127.0.0.1 | OAuth with PKCE, public client | `lib/data/vesopa_sso.dart` |
| Printing the board | Windows printers on this PC | local | none | `lib/printing/kitchen_print.dart` |
| Updates | installer URL from the back office (admin.vesopa.com files); Microsoft Store for Store copies | kitchen downloads | SHA-256 check | `lib/data/app_update.dart` |

## Structure

Generated folders are not described: `build/` (including
`build/store/vesopa-kitchen-store.msix` and `build/symbols`), `.dart_tool/`,
`windows/flutter/ephemeral/`.

```
vesopa_epos_kitchen/
  pubspec.yaml             version, dependencies, msix_config (Store identity)
  dart_test.yaml           `live` tag (tests against a real back office)
  VesopaKitchenDemo.MP4    competitor reference recording; git-ignored, not committed
  lib/
    main.dart              start-up, full screen, update and repair checks, settings restore
    config/constants.dart  server switch, API base, WebSocket URL, kitchenAppVersion
    touch_gate.dart        touch on or off, decided on the till
    data/
      kitchen_api.dart     every HTTP call to the back office
      live_link.dart       the WebSocket push ("go and look")
      ticket.dart, ticket_board.dart
                           ticket model and the board (cache, offline bumps, re-send)
      screen_profile.dart  which screen this machine is and which stations it watches
      kitchen_session.dart sign-in state
      kitchen_branding.dart start screen and branding
      kitchen_chime.dart   new-order sound (triple beep)
      kitchen_stock.dart   dishes left, sold out, wastage
      dinein_inbox.dart, dinein_orders.dart
                           QR orders waiting to be picked up
      providers.dart       Riverpod providers
      licence.dart, terminal_sync.dart, app_update.dart, activity_log.dart,
      hardware.dart, hardware_fingerprint.dart, startup_repair.dart,
      trusted_roots.dart, notifications.dart, vesopa_sso.dart
                           shared with the till and display (copied, not a package)
      lan/                 Local Link, copied from the till by tool/sync_lan_link.py
    printing/kitchen_print.dart
                           print the board when the screen has to be abandoned
    ui/
      kitchen_shell.dart   header, tabs (Open, Counts, Stock, Completed), sign out
      open_board.dart, counts_board.dart, stock_board.dart, completed_board.dart
      ticket_detail_sheet.dart  the whole ticket, all stations
      splash_screen.dart, branding_page.dart
      sign_in_page.dart, settings_page.dart, info_page.dart, hardware_page.dart,
      access_key_dialog.dart, licence_panel.dart, board_scale.dart, kitchen_tiles.dart,
      quit.dart, theme.dart, theme_controller.dart
      widgets/             ticket card, board grid, dine-in strip, on-screen keyboard,
                           password prompt, brand marks
  test/                    board, rows, scale, sites, branding, keyboard, stock, LAN, licence hold,
                           QR orders, splash, startup repair, theme, live sign-in (tag live)
    fixtures/              board.json and profile.json captured from a real server
  tool/                    make_icons.py, make_windows_icon.dart
  docs/                    architecture.md (start here), microsoft-store.md, original-brief.md,
                           reference-kitchen-demo.md, release notes 1.4.0 and 1.4.5
  assets/                  kitchen_mark icon, Open Sans fonts
  windows/                 runner (Win32 host) and nethelper (admin helper service, shared with the till)
```

## Build, run, test and release

```bash
flutter pub get
flutter run -d windows                                       # against the live server
flutter run -d windows --dart-define=USE_LIVE_SERVER=false   # against localhost:5060
flutter run -d windows --dart-define=API_HOST=192.168.1.42   # a dev server on the LAN
flutter build windows --release
flutter test                                                 # the board, against real server JSON
flutter test --tags live                                     # against a real back office (needs defines)
dart run msix:create                                         # Store package (store: true)
cd ../vesopa_server && npm test                              # the server routes, no database needed
```

`API_BASE` and `WS_URL` override the pair completely, for staging.

Release:

1. Raise `version:` and `msix_version:` in `pubspec.yaml` and
   `kitchenAppVersion` in `lib/config/constants.dart`.
2. GitHub Actions > **Windows - till release**
   ([.github/workflows/windows-till-release.yml](../.github/workflows/windows-till-release.yml))
   with app `kitchen`: builds, signs and puts the installer on
   admin.vesopa.com/downloads. Its Store step is for the till only. Local
   alternative: `tool/build-installers.ps1 -Apps kitchen -Publish`.
3. Store: build the MSIX and send it with `ms-store-submission-client`
   (notes file `notes-<msix_version>-kitchen.txt`) or upload it by hand. See
   [docs/microsoft-store.md](docs/microsoft-store.md) and
   [RELEASING.md](../RELEASING.md).
4. Venues update only when the owner says so:
   `python tool/update_venue_versions.py --only kitchen`.

## Status

- **1.7.24** (2026-11-05): access keys and settings kept in the back office;
  tokens no longer expire. Listed for the Store in
  `tool/release_store_2026_11_05.py`; whether Microsoft certified it was not
  checked. Pontardawe force-updated to the newest kitchen installer on
  2026-11-22.
- 1.7.23 (2026-11-03): Network and hardware page. 1.7.21 (2026-11-02):
  connected devices. 1.7.20: offline catch-up.
- 1.7.17 to 1.7.19 (2026-10-29): sign-out asks for the Vesopa password, level
  rows, A+ / A- to make orders bigger, a finished ticket no longer comes back
  from the local link.
- 1.7.16 (2026-10-27): Local Link. 1.7.15 (2026-10-26): screen kept awake and
  chiming. 1.7.14: triple beep on a new order.

## What's left

- [ ] Release the kitchen code changed since 1.7.24: master and slave Local Link (2026-11-15, commit 01a339d7) and Independent mode (2026-11-25, commit 04c6e938) are in `lib/data/lan/` but the version is still 1.7.24. Needs a version bump, build, admin upload and Store. Source: git log, 2026-11-25. Waits on: code, then owner to say when venues update. Built, not released.
- [ ] Store uploads and signing are blocked by the Entra app "Vesopa" being Microsoft-Account-only (AADSTS9002346). Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: owner (Microsoft Entra).
- [ ] Go kitchen tickets on paper at Pontardawe: retest with a food item, and check the KP1 station's delivery mode and that a printer is bound to KP1 on the till. Source: memory notes go-kitchen-paper-printing, 2026-11-07, and pontardawe-setup-facts, 2026-10-12 (may be stale). Waits on: club / owner.
- [ ] Health report to admin Fleet: `HardwareReporter` is in `lib/data/hardware.dart` but never started, so Fleet shows no health for kitchen screens. Source: memory notes admin-fleet (undated); code confirms. Waits on: code.

## Handover notes

### The one idea

The till already decides, per product, which **stations** (`KP 1`…`KP 6`) a line
belongs to. That routing is set in the back office and it does not change. All
this adds is a second **delivery mode** for it:

| Mode | What happens when a line routed to KP 3 fires |
| --- | --- |
| `printer` | A ticket prints at KP 3. **The default, and what every venue does today.** |
| `screen` | It appears on every kitchen screen watching KP 3. No paper. |
| `both` | Both. |

A venue that upgrades and never opens the kitchen app prints exactly as it did
yesterday.

### Getting a venue running

1. **Back office → Kitchen screens.**
   - Create a **kitchen login** (a short username and a password — this gets
     typed on glass with a finger, so keep it short).
   - Optionally define **screens**: named boards, each watching some stations.
     A kitchen with one screen needs none of this.
   - Set the **delivery** for each station to Screen or Both.
2. **On the kitchen machine**, run the app and sign in with the venue's office
   email and the kitchen login (or with Vesopa, or with an access key from
   Devices > Terminals). Pick which screen this machine is.
3. **Ring something up** on a till. It appears on the board.

Delivery can also be set from a till, under **Settings › Printing › Kitchen
screens** — which is usually where the person plugging the screen in is
standing.

### Making it yours

**Back office → Kitchen screens → Start screen & branding.** A logo, a name, a
line under it and two colours, applied to every kitchen screen in the venue and
shown on the animated start screen while the app launches. Leave a box empty and
it falls back — to your receipt logo, then to the built-in Vesopa mark — so a
venue that sets nothing looks exactly as it does today.

The same panel is on the screen itself, under **Settings › Start screen &
branding**, because the person who can see that a colour is wrong is standing in
the kitchen. Changing it from there costs the kitchen password. The logo is the
one thing you can only set in the back office: a screen running full screen with
no keyboard is a poor place to go looking for a file.

The start screen never delays an order — the board loads behind it, one tap
skips it, and it can be switched off altogether.

### Closing a screen

The window has no X and no minimise button, so there are two ways out and they
ask for different things:

- **Sign out** (header) asks for the **kitchen password** (a screen set up with
  Vesopa confirms the Vesopa password instead, since 1.7.17). It throws the
  token away, so coming back needs the venue's office email and the kitchen
  login.
- **Settings › Exit application** just asks you to confirm. Starting the app
  again brings the screen back signed in.

The app runs full screen with the close and minimise buttons disabled — a
kitchen screen that gets minimised keeps *looking* like a working computer, and
the orders behind it are only discovered when a customer asks where their food
is.

### The screens

| Tab | What it is for |
| --- | --- |
| **Open** | The board. Oldest first; anything rushed first of all. |
| **Counts** | Everything outstanding, added up by item — *7 × Crispy Chicken Burger*. Prep rather than orders, and the one view a printer can never give you. |
| **Stock** | How many more of each dish can be made, Sold out (takes it off the QR menu and kiosk), wastage. |
| **Completed** | The recall window. Green cards, newest first, each with **Recall Order**. |

On a card: **Details** opens the whole ticket, including the lines that went to
other stations. **Done** bumps it. A **long press on the header** rushes an
order to the front of the board.

Off the header: **print** the board (for when the screen has to be abandoned
mid-service), **settings** for this machine, **info** for support, **sign out**.

### Ageing

| Age | Header |
| --- | --- |
| Fresh | Slate |
| Past the warn threshold (8 min) | Amber |
| Past the late threshold (15 min) | Red, pulsing |
| Completed | Green |
| Rushed | Indigo, sorted to the front |

Both thresholds are per screen, set in the back office.

### When the network goes

It will, so:

- The last board is cached and re-drawn on launch — a screen that boots offline
  shows what it knew, not a spinner.
- A persistent bar says so. Not a toast: a toast that a chef missed is worse
  than no warning at all.
- Bumps made offline are applied immediately and re-sent when the link returns.
  Every action is idempotent, so a double-send costs nothing.
- On the till side, a ticket that cannot be delivered is queued for ten minutes
  and then dropped. A kitchen ticket delivered forty minutes late is worse than
  one never delivered, because somebody will cook it.
- With the Local Link, tills hand tickets to the screen over the venue's own
  network while the internet is down.

### Tests

```bash
cd vesopa_epos_kitchen && flutter test   # the board, against real server JSON
cd vesopa_server       && npm test       # the routes, no database needed
```

The Flutter fixtures in `test/fixtures/` are captured from a running server by
`vesopa_server/test/capture-fixtures.js`, not hand-written — the seam between the
server's JSON and these models is the one most likely to be wrong, and a
hand-written fixture would agree with whatever the models already did.

There is an end-to-end suite against a real MySQL too; see
`docs/architecture.md` §11.

### Where things are

| | |
| --- | --- |
| `docs/architecture.md` | **Start here.** Why a ticket is one row per fire, how bumping works across stations, what is authorised how. |
| `docs/reference-kitchen-demo.md` | Notes from the competitor recording the brief points at. |
| `docs/original-brief.md` | What was asked for, unedited. |
| `docs/microsoft-store.md` | The Store identity, how to build the MSIX, and the pre-submission checklist. Why the identity still says "EPOS": it is immutable. |
| `lib/data/` | Models, the API client, the socket, the board. |
| `lib/ui/` | The board, the tabs, the chrome, the on-screen keyboard. |

Server side: `vesopa_server/src/kitchen.js`, `schema_kitchen.sql` and
`schema_till_kitchen.sql`. Till side: `vesopa_epos/lib/data/kitchen_screens.dart`
and `kitchen_printing.dart`.

The reference recording (`VesopaKitchenDemo.MP4`) is deliberately not committed
(it is in `.gitignore`) — eleven megabytes of shaky phone footage in every clone
is a poor way to carry a handful of design decisions.
`docs/reference-kitchen-demo.md` is what it says.
