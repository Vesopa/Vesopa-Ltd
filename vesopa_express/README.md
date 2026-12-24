# Vesopa Express

The self-service ordering kiosk for Vesopa EPOS. A customer taps **Touch to
start**, chooses eat in or take away, builds a basket from the venue's own menu,
pays on the Dojo card machine beside the screen, and walks away with a
collection number. The kitchen gets the ticket, the till is told, and a
collection board shows the number go from *Preparing* to *Ready*. Venues run
it on a Windows kiosk (portrait first; it adapts to landscape and any screen
size by the shape of the window, not by the device). Flutter, so Android and
iOS can come later from the same code. Microsoft Store listing **Vesopa
Express**, Store ID **9N5W5VLP2948**
(https://apps.microsoft.com/detail/9N5W5VLP2948), package identity
`MeirionDavies.VesopaExpress`, publisher *Vesopa EPOS Ltd*. It is also
installed from Vesopa's own installer (admin.vesopa.com Downloads). Current
version: **1.0.16** (`pubspec.yaml`: `version: 1.0.16+17`,
`msix_version: 1.0.16.0`).

![The mark](assets/brand/express_mark_256.png)

## How it fits with the other Vesopa apps

```
 kiosk (this app)  ──HTTPS──▶  backoffice.vesopaepos.com  ──▶  Dojo (card machine)
   no secrets                  vesopa_server/src/express_kiosk.js
   draws screens               prices the basket, holds the Dojo key,
   polls its order             writes the sale + kitchen ticket once paid
                                     │
                    kitchen screens ◀┤ (the till's own ticket tables)
                    tills          ◀┤ (express.order broadcast, /till/express/*)
                    TV board       ◀┘ /express/board/<secret>
```

* **Nothing is a sale until the money is in.** An order is created
  *awaiting payment* with a number. Only when Dojo reports it **Captured** --
  seen by the kiosk's poll, by the Dojo webhook, or by the sweep that looks
  after kiosks switched off mid-payment -- does the server write the sale, raise
  the kitchen ticket and tell the venue. Once, whichever gets there first.
* **The kiosk never holds a Dojo key.** The server creates the intent and
  starts the card machine; the kiosk asks how it is going. Dojo ignores
  idempotency keys, so the intent is created once per order and reused on
  *Try again*.
* **The menu is the venue's Dine-in menu** -- dishes, pictures, allergens and
  add-ons -- priced live from the catalogue by the same function the QR menu
  uses (`vesopa_server/src/menu_core.js`).
* **Off by default.** A venue turns it on in the back office under
  *Dine-in & QR › Vesopa Express*.
* **Tills (vesopa_epos)** show a card for each paid kiosk order with Ready /
  Collected, take payment for pay-at-counter kiosk orders, and print kiosk
  tickets on printer-only kitchen stations (claimed from
  `/till/express/print-queue`, so two tills never print the same one).
* **Kitchen screens (vesopa_epos_kitchen)** get kiosk tickets like any till's.
* **admin.vesopa.com** sets which version each venue runs (Versions) and can
  pause a licence; the kiosk follows both.
* **Vesopa Auth (auth.vesopa.com)** signs a manager in once to commission the
  kiosk.

The original plan, and where the build departs from it and why, is
[tasks.md](tasks.md). The second plan (meals, ticket printer, till alerts,
Store) is [planAgain.md](planAgain.md); the owner's instructions for it are
[now.md](now.md).

## APIs and connections

### Settings fixed at build time (`--dart-define`, see [.env.example](.env.example))

| Name | Default | What |
| --- | --- | --- |
| `EXPRESS_API` | `https://backoffice.vesopaepos.com` | The back office (`lib/config/constants.dart`) |
| `EXPRESS_WINDOWED`, `EXPRESS_W`, `EXPRESS_H` | false, 608, 1080 | Development and screenshots: a window instead of the kiosk lock |
| `EXPRESS_TOKEN` | blank | Integration tests only: a kiosk token minted for the test venue |

### Back office endpoints the kiosk calls

Base `https://backoffice.vesopaepos.com`. After commissioning every call
carries `Authorization: Bearer <kiosk token>` (a signed JWT with
`scope: 'express'`, checked against `epos_express_kiosks.revoked_at` on every
request). From `lib/data/api.dart`, `licence.dart`, `activity_log.dart`.

| Purpose | Endpoints |
| --- | --- |
| Is it on, and commissioning | `GET /api/express/vesopa/enabled`, `POST /api/express/commission` (with the Vesopa ID token) |
| Config and menu | `GET /api/express/kiosk/config` (settings, passcode salt and hash, payment modes, receipt mode, branding, version to run), `GET /api/express/kiosk/menu` |
| Exit passcode | `POST /api/express/kiosk/passcode` (online; with no network the kiosk checks the PBKDF2 hash from its config) |
| Orders and payment | `POST /api/express/kiosk/orders`, `GET /api/express/kiosk/orders/:publicId`, `POST …/:publicId/retry`, `POST …/:publicId/cancel` |
| Memberships at the kiosk | `GET /api/express/kiosk/memberships/plans`, `POST …/memberships/lookup`, `POST …/memberships/orders` |
| Licence | `GET /api/licence/state` |
| Activity log | `POST /activity/v1/events` (taps, screens, errors; also a local log under `%LOCALAPPDATA%\Vesopa\…\logs`) |

Served by the same server for other callers (not by the kiosk):
`/api/express/settings`, `/kiosks`, `/terminals`, `/orders`, `/meals` (back
office); `/till/express/orders`, `/till/express/print-queue` (tills);
`/express/board/:token` and `/data` (the collection board on any TV).

### Other connections

| Service | Host | Direction | How it authenticates | Where |
| --- | --- | --- | --- | --- |
| Vesopa Auth | auth.vesopa.com | the kiosk opens the browser, PKCE, loopback redirect `http://127.0.0.1:<port>` | manager's Vesopa account | `lib/data/vesopa_sso.dart` |
| Dojo | Dojo's API | **server only** (intents, card machine sessions, webhook) | server `.env`: `EXPRESS_DOJO_API_KEY`, `DOJO_SOFTWARE_HOUSE_ID`, `DOJO_RESELLER_ID`; a venue's own key sealed with `EXPRESS_SECRET_KEY` | `vesopa_server/src/express_kiosk.js`, `dojo_client.js` |
| Updates (own installer) | admin.vesopa.com Downloads | the kiosk downloads the installer the back office names and runs it silently | version set on admin.vesopa.com Versions | `lib/data/app_update.dart` |
| Updates (Store copy) | Microsoft Store | Windows' Store update service | the Store | `windows/runner/store_update.cpp` |
| Receipt printer | local | Windows printer, USB direct, or network `IP:9100` (ESC/POS) | none | `lib/printing/` |
| Microsoft Store (Partner Center) | Store submission API | release script / hand upload | `MS_STORE_CLIENT_ID` / `MS_STORE_CLIENT_SECRET` (blocked, see What's left) | `ms-store-submission-client/` |

The kiosk trusts Let's Encrypt's roots itself (`lib/data/trusted_roots.dart`).

## Structure

```
vesopa_express/
  pubspec.yaml               version 1.0.16+17; msix_config (Store identity, store: true)
  .env.example               the --dart-define settings (no secrets)
  tasks.md                   Kimi K3's first plan and the as-built departures, status 2026-09-11
  planAgain.md               second plan (2026-09-11): meals, ticket, till alerts, Store, what comes after
  now.md                     the owner's instructions for the second release and the Store identity
  lib/
    main.dart                start-up, activity log
    config/constants.dart    API base, version constant, test token
    data/
      api.dart               the calls to the back office
      session.dart           who the kiosk is, whether its venue wants it, its menu
      order_flow.dart        one customer's visit, as a state machine; resumes a payment after a restart
      basket.dart            what the customer has chosen, before it is an order
      models.dart            what the back office sends, as Dart
      passcode.dart          PBKDF2 exit check, byte-identical to the server's
      vesopa_sso.dart        Continue with Vesopa (PKCE, system browser, loopback)
      licence.dart           the venue's licence as this device sees it; pause and lock
      hardware_fingerprint.dart   the machine hash a licence is bound to
      app_update.dart        moving to the version admin.vesopa.com sets (installer or Store)
      activity_log.dart      taps, screens, errors to the back office's Activity Log
      receipts.dart          this kiosk's printer, printing an order
      startup_repair.dart    getting a screen that will not start, started
      trusted_roots.dart     Let's Encrypt roots
    l10n/strings.dart        every word, English and Welsh (Welsh is a draft, hidden by the server)
    platform/kiosk_window.dart   the full-screen lock
    printing/                ticket_builder (ESC/POS), ticket_printer (which printer), windows_printing
    ui/
      app.dart               the one screen and its watchers (idle, updates)
      theme.dart, licence_panel.dart
      pages/                 setup, ordering (attract, eat in/take away, menu, dish, basket, name, pay choice),
                             meal_builder ("make it a meal"), paying (and the number), membership,
                             settings, settings_printer
      widgets/               common pieces, marks (Express's and Vesopa's)
  windows/runner/            Windows runner; store_update.cpp (Store in-place updates)
  assets/                    brand/ (mark, icon, tiles), fonts/
  test/                      basket, licence hold, membership, models, passcode, startup repair, ticket,
                             widget, screens_gallery (every screen to test/gallery/*.png)
  integration_test/          live_kiosk_test.dart, live_meal_test.dart (against production, test venue)
  tool/
    make_icons.py            draws the mark, icon and tiles from the V's geometry
    make_store_art.py        Store tiles and poster
    make_store_hero.py       the 16:9 Store hero
    fake_printer.py          a pretend network printer for testing tickets
  android/, ios/             Flutter defaults (no kiosk lock there yet)
```

Generated, not in git: `build/`, `.dart_tool/`, `.flutter-plugins-dependencies`.

## Setting a kiosk up

1. In the back office: **Vesopa Express › Settings** -- tick *Run Vesopa
   Express kiosks at this venue*, choose eat in / take away and how customers
   pay, and save. Set a passcode there, or let the first kiosk choose one.
2. On the kiosk: open Vesopa Express and press **Continue with Vesopa** as a
   manager of the venue. The browser opens; sign in; come back.
3. If the venue has no passcode yet, choose one on the kiosk (4-8 digits).
4. Back office: **Vesopa Express › Kiosks** -- name the kiosk and pair it with
   the Dojo card machine beside it. Card payments appear on the kiosk within a
   minute.
5. Optional: open the **collection board** address (Settings tab) on any TV.
6. Optional: on the kiosk, Settings › **Receipt printer** (Windows, USB direct
   or network) and Test print. The venue chooses always / ask / never.
7. Optional: back office **Vesopa Express › Meals** to offer "make it a meal"
   (a meal is a catalogue product whose modifier questions are its steps).

**Leaving kiosk mode:** hold the **bottom-left corner for three seconds** on
any screen, type the passcode, then *Exit Vesopa Express*. It works with no
network. Five wrong tries rest the pad for a minute.

**Locking the machine too:** the app cannot be closed or minimised from the
screen, but Windows' own *Assigned Access* ("kiosk mode", Settings › Accounts
› Other users › Set up a kiosk) is what stops the Start menu, the taskbar and
Ctrl+Alt+Del. Use it on any kiosk facing the public.

## Accessibility and language

Every customer screen has **High contrast** and **Lower the screen** (reach
mode: everything interactive in the bottom two thirds, for somebody ordering
from a wheelchair), and **English / Cymraeg** once Welsh is turned back on.
They are cleared when the order ends -- they belonged to that customer. An
untouched basket asks *Still there?* and clears itself after the venue's idle
time.

The Welsh is a **draft** and must be checked by a Welsh speaker before a venue
shows it to the public (`lib/l10n/strings.dart`). It is hidden by the server
(`vesopa_server/src/express_kiosk.js`): bringing it back is adding `'cy'` to
the languages there, not a kiosk release.

## Build, run and test

```bash
flutter pub get
flutter run -d windows --dart-define=EXPRESS_WINDOWED=true
flutter run -d windows --dart-define=EXPRESS_WINDOWED=true --dart-define=EXPRESS_W=1280 --dart-define=EXPRESS_H=720
flutter run -d windows --dart-define=EXPRESS_API=http://127.0.0.1:4000

flutter analyze
flutter test                                   # unit + widget
flutter test test/screens_gallery_test.dart --update-goldens   # every screen, to test/gallery/*.png
```

The server half has its own real-database test
(`vesopa_server/test/express.test.js`: one sale per payment when a poll and a
webhook race, one intent per order, tenancy, the board, the sweep; 45 checks
when written) and a live check against production that creates and removes
only its own rows (`vesopa_server/tool/verify-express-live.js`). Trap: the
repo's `tasks.md` records that `express.test.js` fails 48 of 66 on a clean
tree because its scratch database lacks `bo_till_seats` (not a regression).

## Packaging and release

There is no GitHub Actions workflow for Express (it is not in
`windows-till-release.yml` or [../RELEASING.md](../RELEASING.md)). Releases are
built on the Windows PC.

`msix_config` in `pubspec.yaml` carries the identity Partner Center reserved
(`MeirionDavies.VesopaExpress`, publisher `CN=3AD172E6-…`, *Vesopa EPOS Ltd*)
and `store: true`: the Store signs the package, so no certificate is involved.
`dart run msix:create` builds `build/store/vesopa-express-store.msix`; upload
it with the version in its name (`vesopa-express-store-1.0.0.0.msix`), because
a package that replaces another must not share its file name. Check the
package's version before staging: msix:create can fail on a read-only
`Images` folder and leave the old package behind.

Bump `version:` and `msix_config.msix_version` together for every
submission, including a resubmission after a failed certification — the Store
never takes a version twice, and its last part must be 0. Also bump
`ExpressConfig.version` in `lib/config/constants.dart`.

The first release (1.0.0.0) was typed into Partner Center by hand: the Store
API cannot fill in an app's first submission (see "A new app's first
submission" in `ms-store-submission-client/README.md`). What went into it —
the listing, the properties and which picture goes where — is
`ms-store-submission-client/listings/express-1.0.0.0.json`. The Store's
pictures are drawn by `tool/make_store_art.py` (tiles and poster) and
`tool/make_store_hero.py` (the 16:9 hero: a generated restaurant with the real
app put on the kiosk's screen). From 1.0.1.0 a release is `stage.js` then
`commit.js` under the name `vesopa-express`, like the till's
(`ms-store-submission-client/examples/`, release notes
`notes-<version>-express.txt`).

The last release used a script: `python tool/release_express_loyalty_2026_10_20.py`
(steps build, installers, store; `--from store` to resume). The own-installer
build is `tool/build-installers.ps1 -Apps express` and
`tool/publish_installers.py express` (admin.vesopa.com Downloads). A venue
moves to a version only when the owner sets it on admin.vesopa.com Versions.

## Status

- 2026-09-10: server half live on backoffice.vesopaepos.com (backup
  `backup/pre_express_20260910-233756.sql`); live check 12/12, a real sandbox
  card order paid end to end.
- 2026-09-11: meals, the kiosk's own ticket printer, Store listing; Store
  identity reserved (Store ID 9N5W5VLP2948). 1.0.1.0 for the sign-in fix
  (2026-09-12).
- 2026-09-27: till side built (kiosk order cards, kiosk tickets on
  printer-only stations); sold-out from the stock ledger (1.0.5).
- 2026-10-04: join or renew a membership at the kiosk, paid by card (1.0.8).
- 2026-10-05 to 10-13: per-venue versions, Store copies follow admin versions,
  pause notice, Let's Encrypt roots, start after a power cut (1.0.15).
- 2026-10-20: **1.0.16**, updates on admin's say-so (install now or at a set
  time, 30-second countdown). Release script ran build, installers and Store
  stage/commit. Whether the Store certified 1.0.16 is not recorded here.

## What's left

- [ ] Welsh: a Welsh speaker checks `lib/l10n/strings.dart`, then add `'cy'` back in `vesopa_server/src/express_kiosk.js`. (tasks.md P0.6 and planAgain.md §6, 2026-09-11; waits on a Welsh speaker / owner)
- [ ] Microsoft Store uploads are blocked: the Entra app "Vesopa" is Microsoft-Account-only (AADSTS9002346), so no client secret signs in to Partner Center, and installers are unsigned meanwhile. The next Express release needs a hand upload of the msix, or the owner fixes the Entra app. (OWNER-REQUESTS.md, 2026-11-30; owner / Microsoft)
- [ ] Confirm what the Store serves now (1.0.16 certified or not). (release script, 2026-10-20; owner) - unverified
- [ ] A live order page by QR code on the number screen (Preparing → Ready on the customer's phone). (planAgain.md §6, 2026-09-11; code)
- [ ] Loyalty at the kiosk: scan the loyalty card or type the number, earn points. (planAgain.md §6, 2026-09-11; code)
- [ ] Promo codes and the venue's offers (mix & match) priced at the kiosk. (planAgain.md §6, 2026-09-11; code)
- [ ] Smarter "may we suggest", from the basket and the venue's sales. (planAgain.md §6, 2026-09-11; code)
- [ ] Meals on the QR table menu (data and pricing shared, page missing; server/web work). (planAgain.md §6, 2026-09-11; code)
- [ ] Table service: "take a number to your table". (planAgain.md §6, 2026-09-11; code)
- [ ] Audio accessibility: text-to-speech with a headphone jack. (planAgain.md §6, 2026-09-11; code)
- [ ] Kiosk funnel analytics: started, abandoned, paid, average basket, upsell take-up. (planAgain.md §6, 2026-09-11; code)
- [ ] Android and iOS kiosks: needs a lock story (Android lock task mode, iPad Guided Access). (planAgain.md §6, 2026-09-11; code)
- [ ] Refunds and offline ordering at the kiosk: non-goals for v1, still later. (tasks.md, 2026-09-11; code)
- [ ] Payments are Dojo only at the kiosk; Stripe and Teya (used by the tills and Go) are not offered. (code, 2026-12-08) - no request found, noted for completeness
- [ ] Server test: `express.test.js` fails 48 of 66 on its scratch database (`bo_till_seats` missing). (../tasks.md, recorded at 11f6265; code)
- [ ] Code: `ExpressConfig.build` in `lib/config/constants.dart` is 9 while `pubspec.yaml` is build 17. (code, 2026-12-08)

## Handover notes

- The owner's brief for the first build is kept only on the build machine
  (`vesopa_expresss/newapp.md`, gitignored) because it carries a Dojo sandbox
  key. Nothing secret goes in this folder.
- The kiosk is a public client on a screen among strangers: it holds no
  secrets. Everything that moves money lives in the server `.env`.
- Live checks use the test venue The Vesopa Kitchen only, and remove what they
  make.
- A venue's live Dojo online key (`sk_prod`) is sealed into
  `epos_express_settings.dojo_key_enc`; the Tap to Pay and QR Pay paths on the
  server read it too. Never copy it between venues.
- Store icons: `trim_logo: false` keeps the whole V on the tile (all five
  Windows apps).
