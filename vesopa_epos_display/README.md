# Vesopa Customer Display

Vesopa Customer Display is the customer-facing screen for the Vesopa EPOS till.
It shows the customer their bill while it is rung up, the card machine's
progress during a card payment, a QR code, and the venue's adverts (full screen
when the till is quiet). It is a Flutter app for Windows. It usually runs on the
till PC's second monitor, but can run on another PC or on a TV-sized screen. It
is set up from the till; the screen itself has only a faint settings cog.
Current version: **1.7.13** (`pubspec.yaml` `version: 1.7.13+38`,
`msix_version: 1.7.13.0`, `displayAppVersion` in `lib/data/vesopa_setup.dart`).
Shipped on the Microsoft Store (Store ID `9P8JCLQ5M3SQ`, package identity
`MeirionDavies.VesopaDisplay`, display name "Vesopa Customer Display", publisher
`Vesopa EPOS Ltd`) and as an EXE installer on https://admin.vesopa.com/downloads.
Deep-link scheme: `com.vesopa.display:`. Pontardawe RFC runs it on its lounge
till PC.

## How it fits with the other Vesopa apps

- **Vesopa EPOS till** (`vesopa_epos/`): the source of everything shown. Same
  PC: the till listens on 127.0.0.1 and writes its port to `link.json` beside
  the basket file; the display connects to that local WebSocket, and reads the
  basket file as a fallback. Another PC: the display shows a four-digit code,
  the till connects it, and the back office relays basket, settings and status
  (`src/display_link.js` on the server). Messages: `display.basket` and
  `display.control` in, `display.status` out. The till owns every setting
  (`lib/data/control.dart`).
- **Back office** (https://backoffice.vesopaepos.com): sign-in, licence and
  access key, per-terminal settings, the local-link key, the activity log.
- **Local Link**: joins the venue's link with the tills and kitchen screens
  (UDP 47820, TCP 47821), so it keeps working without internet.
- **Vesopa Go**: can lock or unlock touch on the display, like the till. A
  member card tapped or a pass scanned on the display reaches the till as a
  swipe.
- **auth.vesopa.com**: "Continue with Vesopa" to set the display up.
- **admin.vesopa.com**: Versions and Downloads for updates (`lib/data/app_update.dart`).

## APIs and connections

Base URL: `displayApiBase` in `lib/ui/connect_page.dart`, default
`https://backoffice.vesopaepos.com` (build-time override with `--dart-define`).

| Purpose | Endpoints | Where in the code |
| --- | --- | --- |
| Sign-in and licensing | `/api/display/login`, `/api/display/vesopa/enabled`, `/api/display/vesopa/commission`, `/api/terminal/license` (venue code + terminal number + access key), `/api/licence/state` | `lib/data/vesopa_setup.dart`, `lib/data/licence.dart`, `lib/ui/access_key_dialog.dart` |
| Per-terminal settings | `/api/device/terminal`, `/api/device/terminal/settings` | `lib/data/terminal_sync.dart` |
| Local link support | `/api/lan/key`, `/api/lan/main-till`, `/api/lan/devices`, `/api/lan/report`, `/api/lan/conflicts`, `/api/lan/commands`, `/api/lan/commands/:id/result`, `/health` | `lib/data/lan/lan_service.dart` |
| Activity log | `POST /activity/v1/events` | `lib/data/activity_log.dart` |
| Relay to a till on another PC | `wss://backoffice.vesopaepos.com/ws` | `lib/data/till_link.dart` |
| Health report | `POST /till/health` (code present in `lib/data/hardware.dart`, but the reporter is not started in this app) | `lib/data/hardware.dart` |

Authentication: the display's own token (from display sign-in, Vesopa
commission or access key) as `Authorization: Bearer <token>`. Since 2026-11-05
display tokens no longer expire at 90 days. Stored in local preferences only.

| Service | Host / port | Direction | Authentication | Code |
| --- | --- | --- | --- | --- |
| Till on the same PC | 127.0.0.1, port from `link.json`; basket and status files in the till's shared folder | display to till | local only | `lib/data/till_link.dart`, `basket_feed.dart`, `pairing.dart` |
| Local Link | UDP 47820 (discovery), TCP 47821 (link) | display to tills and kitchen screens | venue link key from `/api/lan/key`, encrypted | `lib/data/lan/` |
| Vesopa sign-in | https://auth.vesopa.com (`/oauth/authorize`, `/oauth/token`) | display to auth, loopback redirect on 127.0.0.1 | OAuth with PKCE, public client | `lib/data/vesopa_sso.dart` |
| Updates | installer URL from the back office (admin.vesopa.com files); Microsoft Store for Store copies | display downloads | SHA-256 check | `lib/data/app_update.dart` |
| Microsoft Store | `ms-windows-store://pdp/?productid=9PDMNJXNFZCW` (opens the till's listing) | link only | none | `lib/data/deep_links.dart` |

The display holds no payment credentials; card status comes from the till.

## Structure

Generated folders are not described: `build/` (including `build/store/vesopa-display-store.msix`
and `build/symbols`), `.dart_tool/`, `windows/flutter/ephemeral/`.

```
vesopa_epos_display/
  pubspec.yaml               version, dependencies, msix_config (Store identity)
  analysis_options.yaml      lints
  vesopa_epos_display.iml    IDE project file
  lib/
    main.dart                start-up, window on the right monitor, keep awake, touch listener
    touch_gate.dart          touch on or off, decided on the till (or Go)
    data/
      basket_feed.dart       reads the basket the till publishes
      till_link.dart         live WebSocket link to the till (local or relayed)
      pairing.dart           how this screen finds its till
      control.dart           settings sent from the till; status (and stray touches) back to it
      adverts.dart           the venue's adverts from a local folder, and when to show them
      screens.dart           which monitor the window lives on; hides while its monitor is away
      settings.dart          local settings of this screen
      vesopa_setup.dart      sign-in, Vesopa commission, access key; displayAppVersion
      vesopa_sso.dart        auth.vesopa.com sign-in (copy of the till's)
      licence.dart, terminal_sync.dart, app_update.dart, activity_log.dart,
      hardware.dart, hardware_fingerprint.dart, startup_repair.dart,
      trusted_roots.dart, notifications.dart, deep_links.dart
                             shared with the till and kitchen (copied, not a package)
      lan/                   Local Link, copied from the till by tool/sync_lan_link.py
    ui/
      display_page.dart      the screen: split (bill + adverts) and full-screen adverts
      bill_panel.dart        the bill, large type, newest line always visible
      advert_panel.dart      adverts drawn; swipe to the next advert
      card_overlay.dart      card machine progress over the whole screen
      customer_qr.dart       the QR code a customer scans
      tiles.dart, big_screen_settings.dart, board_scale.dart
                             big-screen (TV) tiles, size presets and zoom
      connect_page.dart      sign-in page and the API base constant
      settings_page.dart, settings_controls.dart
                             the one set-up page
      access_key_dialog.dart, licence_panel.dart, hardware_page.dart, quit.dart, theme.dart
  test/                      display, pairing, pairing contract, control, card status,
                             big screen, licence hold, startup repair
  tool/                      build-store-msix.ps1, icon tools
  docs/                      release notes 1.6.3 and 1.6.4, store-listing.md (Store identity and text),
                             store-screenshots-1.6.4/
  assets/brand/              icons and logo
  windows/                   runner (Win32 host) and nethelper (admin helper service, shared with the till)
```

## Build, run, test and release

```bash
cd vesopa_epos_display
flutter pub get
flutter run -d windows
flutter test
dart run msix:create            # Store package (store: true) in build/store/
```

Release:

1. Raise `version:` and `msix_version:` in `pubspec.yaml` and
   `displayAppVersion` in `lib/data/vesopa_setup.dart`.
2. GitHub Actions > **Windows - till release**
   ([.github/workflows/windows-till-release.yml](../.github/workflows/windows-till-release.yml))
   with app `display`: builds, signs and puts the installer on
   admin.vesopa.com/downloads. The workflow's Store step is for the till only.
   Local alternative: `tool/build-installers.ps1 -Apps display -Publish`
   (from a short path: the display's video plugin passes Windows' 260-character
   path limit in a deep worktree).
3. Store: build the MSIX and send it with `ms-store-submission-client`
   (notes file `notes-<msix_version>-display.txt`), or upload it by hand in
   Partner Center. See [RELEASING.md](../RELEASING.md).
4. Venues update only when the owner says so:
   `python tool/update_venue_versions.py --only display`.

## Status

- **1.7.13** (2026-11-30): keeps the screen awake, hides while its monitor is
  away and goes back onto it (`keepOnItsScreen`), part of the lounge-till fix.
  Unsigned installer on admin.vesopa.com; Pontardawe soft-updated the same day.
- **1.7.12** (commit of 2026-11-06): customers can swipe to the next advert.
  Listed for the Store in `tool/release_store_2026_11_05.py`; whether
  Microsoft certified it was not checked.
- **1.7.11** (2026-11-05): access keys and settings in the back office.
- Earlier: member card tap and pass scan reach the till, idle dimming and touch
  lock (with EPOS 1.16.42); Local Link (1.7.6, 2026-10-27); big-screen tiles
  (2026-10-17).

## What's left

- [ ] Publish 1.7.13 to the Microsoft Store (the last Store notes file is 1.7.12). Store upload by API is blocked by the Entra app "Vesopa" being Microsoft-Account-only (AADSTS9002346); the workflow's Store step is till-only. Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: owner (Entra fix or hand upload).
- [ ] Signed build of 1.7.13 (it went out unsigned). Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: owner (Entra), then a re-run.
- [ ] Lounge till fix (screen kept awake, display back on its own monitor, stray touches reported to the till): not yet tried on Pontardawe's lounge till. Source: OWNER-REQUESTS.md, 2026-11-30. Waits on: club (Pontardawe RFC). Released, not tested on site.
- [ ] Health report to admin Fleet: `HardwareReporter` is in `lib/data/hardware.dart` but never started, so Fleet shows no health for displays. Source: memory notes admin-fleet (undated); code confirms. Waits on: code.

## Handover notes

- The display is dark by design (it faces customers under downlights) and has
  one settings page, used on the day it is mounted.
- Shared files (`lib/data/lan/*`, `terminal_sync.dart`, `hardware.dart`,
  `hardware_page.dart`, `licence.dart`, `app_update.dart`, `activity_log.dart`,
  `vesopa_sso.dart`) are copies of the till's. Edit them in `vesopa_epos` and
  copy them with the `tool/sync_*.py` scripts.
- Adverts are read from a folder on the PC, not downloaded, so a slow broadband
  line never stalls a video.
- Before uploading an MSIX, check its `AppxManifest.xml` Version and that
  Publisher is `CN=3AD172E6-2CBA-4B09-AD50-B52C88D57FB3`.
