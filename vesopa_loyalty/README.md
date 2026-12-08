# vesopa_loyalty

Vesopa Loyalty: a venue's own loyalty card, points and news.

This is the Flutter app a venue's customers and members use: a QR members'
card the till scans, points and spending history, membership (join and renew),
the venue's news and notifications, class bookings, Apple Wallet and Google
Wallet cards, and the card on an Apple Watch or Wear OS watch. One build serves
every venue: the venue's name, logo, colours and sign-in methods come from the
back office at run time. It runs in four places:

| Where | What | Identity |
|---|---|---|
| Web | every venue at `https://loyalty.vesopa.com/<slug>/`, and on a venue's own host (member.pontardawerfc.com, member.loughorrfc.site) | served by the back office |
| Microsoft Store | "Vesopa Loyalty", installs as **The Vesopa Kitchen** (the demonstration venue, `LOYALTY_SLUG=thevesopakitchen`) | Store ID 9N6VWPJ25VPH, package `MeirionDavies.VesopaLoyalty` |
| Android / iPhone base build | The Vesopa Kitchen demo app | `com.vesopaepos.thevesopakitchen` |
| Club apps | each club's own store app, made from this project by `tool/make_venue_app.py` | Pontardawe RFC `com.vesopaepos.pontardawerfc`, Loughor RFC `com.vesopaepos.loughorrfc` |

Current version: **1.0.14+16** (`pubspec.yaml`), Store package `1.0.14.0`
(`msix_config.msix_version`). A club app takes its own version from its
`venue.json` (Pontardawe RFC 1.3.7, Loughor RFC 1.1.1).

## How it fits with the other Vesopa apps

- **Back office** (`vesopa_server`, backoffice.vesopaepos.com, also answering as
  loyalty.vesopa.com and the clubs' member hosts) serves everything the app
  shows: `src/loyalty_app.js` (venue branding, sign-in, `/me`, news, push),
  `loyalty_account.js` (account, passkeys, devices), `loyalty_host.js` (the web
  app on loyalty.vesopa.com and `LOYALTY_VENUE_HOSTS`), `venue_looks.js` (a
  club's look on its own host), `wallet*.js` (Apple and Google Wallet passes),
  `app_updates.js` (Windows updates), `firebase_phone.js` (phone sign-in).
  The venue sets the app up in the back office under **Loyalty App**.
- **Vesopa EPOS till** scans the card's QR (the card number) and earns or
  redeems points; the app shows the same ledger.
- **auth.vesopa.com** (`vesopa_auth`): Continue with Vesopa (OAuth, client
  `VESOPA_LOYALTY_CLIENT_ID`). In a club app, Apple, Google, phone and passkey
  buttons all go through it with an `idp` hint.
- **Club folders** ([PontardaweRFC](../PontardaweRFC/README.md),
  [LoughorRFC](../LoughorRFC/README.md)) hold only what is the club's own
  (venue.json, crest, overlay pictures, store text). A fix here reaches every
  club app on its next build.
- **shared/activity-log**: `lib/data/activity_log.dart` is a copy of
  [`shared/activity-log/activity_log.dart`](../shared/activity-log/activity_log.dart);
  edit it there and run `tool/sync-activity-log.sh`.
- **Vesopa Go** reads the members' card by NFC (Go 1.2.70) from the Android
  phone and Wear OS apps' card emulation (`CardHceService.kt`).

## APIs and connections

Base URL: `LOYALTY_API` dart-define, default `https://loyalty.vesopa.com`
(`lib/data/session.dart`). In a browser the venue comes from the address.
Passkey calls in a club app go to `VENUE_PASSKEY_API` (for example
`https://member.pontardawerfc.com`). All calls are in `lib/data/api.dart`
unless named.

| Endpoint (on the back office) | What |
|---|---|
| `GET /loyalty/v1/app/<slug>` | venue branding, sign-in methods, look |
| `POST /loyalty/v1/app/<slug>/code`, `.../verify` and other `/loyalty/v1/app/<slug>/...` | emailed code sign-in and other sign-in steps |
| `POST /loyalty/v1/vesopa` | Continue with Vesopa token exchange |
| `GET /loyalty/v1/me`, `/me/account`, `/me/password`, `/me/phone`, `/me/phone/verify`, `/me/phone/firebase` | the member and their account |
| `/loyalty/v1/me/passkeys`, `/me/passkeys/options`, `/me/devices/<id>`, `/me/signout`, `/me/signout-others` | passkeys and signed-in devices |
| `GET /loyalty/v1/me/history`, `/me/messages`, `/me/messages/<id>` | points ledger, news inbox |
| `POST/DELETE /loyalty/v1/me/photo` | the member's photo |
| `GET /loyalty/v1/me/membership`, `POST /me/membership/checkout`, `GET /me/membership/checkout/<id>` | membership; join or renew through a Dojo checkout |
| `GET /loyalty/v1/me/classes`, `POST .../<id>/book`, `.../<id>/cancel` | class bookings |
| `GET /loyalty/v1/me/wallet`, `POST /loyalty/v1/me/google` | Apple pass link (ten minutes, served from `/wallet/s/...`), Google Wallet save link and linked Google account |
| `POST /loyalty/v1/me/push` | register the device's push token |
| `/loyalty/v1/me/location`, `/me/deletion` | location setting; account deletion |
| `GET /loyalty/v1/app-update` | Windows self-update check (`lib/main.dart`, `lib/data/app_update.dart`) |
| `POST /activity/v1/events` | activity log, batches every 20 seconds (`lib/data/activity_log.dart`) |

Other services:

| Service | Host | Direction | Authentication | Where |
|---|---|---|---|---|
| Vesopa Auth (OAuth, Continue with Vesopa) | `https://auth.vesopa.com` | app to auth | client id `VESOPA_LOYALTY_CLIENT_ID` (dart-define); no secret in the app | `lib/platform/vesopa_sso*.dart` |
| Sign in with Google | `accounts.google.com/o/oauth2/v2/auth`, `oauth2.googleapis.com/token` | app to Google | `GOOGLE_IOS_CLIENT_ID`, `GOOGLE_SERVER_CLIENT_ID` (dart-defines from venue.json) | `lib/platform/native_auth.dart` |
| Sign in with Apple, passkeys | the phone's own APIs | app to OS | none in the app | `native_auth.dart`, `passkey*.dart`, `ios/Runner/AuthBridge.swift`, `android/.../AuthBridge.kt` |
| Firebase Authentication (texted codes) | Firebase project `vesopa`, auth domain `FIREBASE_AUTH_DOMAIN` | app to Firebase | `google-services.json` / `GoogleService-Info.plist` (gitignored) | `lib/platform/firebase_phone.dart` |
| Push notifications | Firebase Cloud Messaging (Android), APNs (iPhone), Web Push (`web/push-sw.js`) | back office to device | the back office holds the FCM and APNs keys | `lib/platform/push*.dart`, `PushService.kt` |
| Apple Wallet | pass from the back office, added with PassKit | app to Wallet | signed by the back office ([passes_and_oauth](../passes_and_oauth/README.md)) | `lib/platform/wallet.dart`, `WalletBridge.swift` |
| Google Wallet | `https://wallet.google.com/` save link from the back office | app to Google | issuer Vesopa Software Ltd on the server | `lib/data/api.dart`, `account_page.dart` |
| Dojo | Dojo's hosted checkout page, opened in the browser | member to Dojo | the venue's Dojo account, held by the back office | `lib/ui/membership_section.dart` |
| Microsoft Store | Windows.Services.Store (Store copy updates) | app to Store | none | `windows/runner/store_update.cpp`, `app_update.dart` |
| Watch | Apple Watch (WatchConnectivity), Wear OS (Wearable Data Layer) | phone to watch | none | `lib/platform/watch.dart`, `ios/Runner/WatchBridge.swift`, `WearBridge.kt` |

## Structure

```
vesopa_loyalty/
  pubspec.yaml            version, dependencies, msix_config (Store identity, demo slug)
  lib/
    main.dart             start-up, providers, Windows update check
    data/                 api.dart (every server call), session.dart (venue and base URL), brand.dart,
                          venue_style.dart (club look), membership.dart, signin.dart, preferences.dart,
                          watch_card.dart, app_update.dart, activity_log.dart (synced copy)
    platform/             per-platform code: passkeys, push, Vesopa SSO, native sign-in, Firebase phone,
                          wallet, watch, screen brightness, device label, page venue (web)
    ui/                   sign_in, onboarding, venue_intro (club opening), rugby_animation, home, card_page,
                          history_page, inbox_page, classes_page, account_page, membership_section,
                          settings_page, licenses_page, venue_page, venue_picker, photo_crop, phone_field, widgets
  android/
    app/                  phone app (Kotlin: MainActivity, AuthBridge, PhoneBridge, PushService,
                          WearBridge, CardHceService for NFC card emulation)
    wear/                 Wear OS app (Compose: Screens, CardTileService, PointsComplicationService,
                          CardHceService, CardListenerService); same applicationId as the phone
    key.properties        upload key settings (gitignored, on this PC only)
  ios/
    Runner/               iPhone app (AuthBridge, PhoneBridge, WalletBridge, WatchBridge, SiriShortcuts)
    VesopaWatch/          Apple Watch app (SwiftUI: Card, Points, Membership, News views)
  web/                    index.html, manifest, push-sw.js (Web Push worker)
  windows/                Windows runner, including store_update.cpp
  assets/                 vesopa-mark.png, brand/ (Store and demo marks), google_wallet/ (Google's button)
  screenshots/store_screenshots_test.dart   draws the store screenshots against a made-up member
  test/                   14 widget and unit tests (sign-in, membership, wallet, Dojo checkout, watch card ...)
  tool/
    make_venue_app.py     makes <venue>/build/app from this project plus the venue's folder
    make_venue_art.py     draws a venue's icons, splash and store pictures from its crest
    make_store_screenshots.py, make_watch_screenshots.py, make_wear_screenshots.py   store screenshots
    make_app_icons.py, make_store_art.py   Vesopa / Kitchen demo icons and Store art
    app_store_connect.py  App Store Connect API: status, prepare, signing, sign-project, store, testflight, submit, withdraw (used by the iOS workflows)
    firebase_android_app.py, firebase_ios_app.py   register the venue's app in Firebase, fetch its config
    verify_android_live.py   drives the live API as the Android app does
  build/, .dart_tool/     generated
```

## Build, run, test and release

```bash
cd vesopa_loyalty
flutter pub get
flutter test                              # test/
flutter run -d chrome --dart-define=LOYALTY_SLUG=thevesopakitchen
flutter build windows --release && dart run msix:create     # Store package in build/store/vesopa-loyalty-store.msix
```

- **Club apps** (Android and Wear OS, iPhone and Apple Watch): GitHub Actions
  [Android - venue app](../.github/workflows/android-venue-app.yml) (modes
  full, listing, build, halt, status, promote; inputs track, part, build,
  wear_version_code, draft) and [iOS - venue app](../.github/workflows/ios-venue-app.yml)
  (modes full, check, listing, publish, withdraw). Both run
  `tool/make_venue_app.py <Venue>` first. Locally: `python vesopa_loyalty/tool/make_venue_app.py PontardaweRFC`,
  then `flutter build appbundle --release --dart-define-from-file=venue_defines.json`
  in `<Venue>/build/app`.
- **Web app** (loyalty.vesopa.com and the member hosts): built with
  `flutter build web --release --base-href /__SLUG__/` by
  `tool/deploy_pontardawe_site.py`, `tool/deploy_pontardawe_app.py` and
  `tool/deploy_brand_and_loyalty_site.py`, and served by the back office.
- **Microsoft Store**: `ms-store-submission-client` with key `vesopa-loyalty`
  (see its README); last release script `tool/release_express_loyalty_2026_10_20.py`.
- **Windows installer**: `tool/build-installers.ps1 -Apps loyalty`.
- See [RELEASING.md](../RELEASING.md) for the whole release order.

## Status

- 2026-09-13: Store name "Vesopa Loyalty" reserved; 2026-09-14 the Store app
  became The Vesopa Kitchen demonstration.
- 2026-09-15: look per venue, photo, membership card, brightness, inbox paging
  ([docs/plan-2026-09-15-loyalty-look-and-fixes.md](../docs/plan-2026-09-15-loyalty-look-and-fixes.md)).
- 2026-09-17: the web app moved to loyalty.vesopa.com/<venue>.
- 2026-10-17: Add to Google Wallet on Android.
- 2026-10-20: Windows 1.0.14 "Updates when Vesopa says" staged for the Store.
- 2026-10-25: location removed, Change venue removed, Firebase phone codes,
  own licences page, no Dojo paying in the iPhone app (owner).
- 2026-11-19: deep links (members' site and /app), newest stable Xcode, Firebase
  iOS settings, Wear OS tracks, Add to Google Wallet on iPhone and iPad,
  TestFlight public link and store status checks for the club apps.
- 2026-11-20: a Google account is linked before Add to Google Wallet; "Added to
  Google Wallet" once saved.
- 2026-11-27: the Wear OS module lets Flutter apply Kotlin; watch versionCode
  can be set by hand (`-PwearVersionCode`, workflow input `wear_version_code`).

## What's left

- [ ] Microsoft Store: whether Loyalty 1.0.14.0 was certified and published is not recorded. Check with `node examples/whats-published.js` in ms-store-submission-client once its sign-in works. Source: git log 2026-10-20. Waits on: owner (Entra app, see ms-store-submission-client), then code.
- [ ] Any Store or signed Windows release is blocked while the Entra app "Vesopa" is Microsoft-Account-only (AADSTS9002346). Source: docs/OWNER-REQUESTS.md, 2026-11-30. Waits on: owner.
- [ ] Membership tiers to show in the app for Pontardawe (Vice President £40, Senior £25, Social £5, Youth £5). Per notes of 2026-10-23; not confirmed in the code. Waits on: code (and owner to confirm).
- [ ] Value of a point per venue: Pontardawe 0.07p per point per Meirion, others 0.05p; the owner was to confirm 7p or 0.07p. Per notes of 2026-10-15. Waits on: owner.
- [ ] Renewing in the app: the owner asked on 2026-09-15 for Google and Apple in-app purchase on phones and Dojo elsewhere. Built instead: Dojo checkout on Android and web; no paying in the iPhone app (owner, 2026-10-25). Store rules keep a real-world membership out of in-app purchase. Source: docs/plan-2026-09-15-loyalty-look-and-fixes.md. Waits on: owner, only if the IAP request still stands.
- [ ] Deep links (member host and `/app`) and the Google Wallet account link reach a club only with its next app build. Source: docs/OWNER-REQUESTS.md, 2026-11-19 and 2026-11-22. Waits on: the club rules below (Pontardawe: owner's say-so).
- [ ] Standing rule: no new Pontardawe RFC app build until the owner says so (2026-11-19). Any change here reaches Pontardawe's store app only then. Source: docs/OWNER-REQUESTS.md.
- [ ] Standing rule: Loughor RFC watch versionCode 10015 is fixed in `LoughorRFC/venue.json` (`wear_version_code`); remove or raise it before the next watch build, as Play never takes a code twice. Source: docs/OWNER-REQUESTS.md, 2026-11-27. Waits on: code, at the next Loughor watch build.
- [ ] iOS builds must use the newest stable Xcode, never a beta (owner, 2026-11-26). Standing rule for `ios-venue-app.yml`.
- [ ] The Vesopa Kitchen demo on Android: the original upload key from the Mac is not on this PC; if that app is already on Google Play its updates need that key. Per notes of 2026-10-25; not checked. Waits on: owner.

## Handover notes

- The base build's Android and iOS id is `com.vesopaepos.thevesopakitchen`; the
  Wear OS app shares the phone's applicationId (a second app under the same
  listing, its own versionCode: 1000000 + build unless set by hand).
- `msix_config.display_name` is "The Vesopa Kitchen" and the identity must
  match Partner Center character for character; a version can never be reused.
  `trim_logo: false` keeps the whole icon. Capabilities: `internetClient` only.
  Languages: `en-gb` only.
- `lib/data/activity_log.dart` is a synced copy: do not edit it here.
- In a browser the venue comes from the address (`/<slug>/`, the old
  `/app/<slug>/`, or the `<meta name="loyalty-venue">` on a venue's own host).
- Getting started with Flutter: https://docs.flutter.dev/.
