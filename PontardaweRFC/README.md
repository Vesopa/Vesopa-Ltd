# Pontardawe RFC app (Android and iPhone)

The club's own members app, under its own name, icon and store listings. It is
the Vesopa Loyalty app (`vesopa_loyalty/`) built for one venue: it opens
straight on Pontardawe RFC (on the web at https://member.pontardawerfc.com/) with no
venue code to type, and everything a member sees inside it (colours, logo,
the welcome line, members-only sign-in, news) comes from Loyalty App in the
back office, as it does on the web.

This folder also holds the club's website **pontardawerfc.com** (`website/`).
Members of Pontardawe RFC (Swansea Valley, est. 1881) use the app and the
members' site; the club's editors write the website's news at
pontardawerfc.com/admin. The club is venue `pontardawe-rfc`, office 35 in the
back office.

| | |
|---|---|
| Android package / iOS bundle id | `com.vesopaepos.pontardawerfc` (Watch app: `.watchkitapp`) |
| App name | Pontardawe RFC |
| Version | **1.3.7, build 14** (`venue.json`) |
| App Store | live since 2026-11-06, Apple ID 6821217200, https://apps.apple.com/gb/app/pontardawe-rfc/id6821217200 (per notes of 2026-11-07) |
| Google Play | `com.vesopaepos.pontardawerfc`; `store/play.json` track `beta` (current track state not checked here) |
| Wear OS / Apple Watch | the members' card, a "My card" Tile and a "Points" complication on Wear OS; the card on Apple Watch |
| Websites | https://pontardawerfc.com (club site, Node, `website/`), https://member.pontardawerfc.com (members' web app, served by the back office), https://menu.pontardawerfc.com (online menu) |
| Colours | club red `#8F0000`, deep `#3F0000`, glow `#C41414`, white |

## How it fits with the other Vesopa apps

What is Pontardawe's own, and lives here:

| | |
|---|---|
| `venue.json` | slug, names, package / bundle id, colours, **version and build number** |
| `brand/crest.png` | the club crest (the logo uploaded in the back office, 512px) |
| `overlay/` | launcher icons, themed and notification icons, the splash pictures, the iPhone app and Watch icons, and the crest the opening animation uses. Drawn from the crest by `vesopa_loyalty/tool/make_venue_art.py`; laid over the project at build time |
| `store/` | Play icon (512), Play feature graphic (1024x500), App Store icon (1024), and the listing text (`listing.md`) |
| `build-android.ps1` | the Android release, on the Windows PC |
| `build-ios.sh` | the iPhone release, on a Mac |

Nothing else is copied: `vesopa_loyalty/tool/make_venue_app.py` makes a fresh
project in `build/app/` (gitignored) from `vesopa_loyalty/` plus the above on
every build, so a fix to the Loyalty app reaches this app the next time it is
built.

- **Back office** (`vesopa_server`): serves the app's data (`/loyalty/v1/...`),
  the members' web app on member.pontardawerfc.com (`LOYALTY_VENUE_HOSTS`,
  `src/loyalty_host.js`), the club's look there (`src/venue_looks.js`), the
  Wallet cards, the menu and orders (`menu.vesopa.com`), and the push
  notifications. Pontardawe's tills, kitchen screen and customer display are
  separate apps (vesopa_epos and friends), updated only when the owner asks.
- **auth.vesopa.com**: Continue with Vesopa, and the Apple, Google, phone and
  passkey buttons (see Signing in).
- **Firebase project `vesopa`**: push on Android, phone codes on every platform
  (custom auth domain member.pontardawerfc.com).
- **Passkeys**: one passkey for app and web, relying party `pontardawerfc.com`
  (the website serves `apple-app-site-association` and `assetlinks.json`).
- The website reads the club's menu, events and tickets from the back office
  and sends orders to the till.

## APIs and connections

**The app** calls the back office at `https://loyalty.vesopa.com` (the
Loyalty app's default) with every `/loyalty/v1/...` endpoint listed in
[vesopa_loyalty/README.md](../vesopa_loyalty/README.md); passkey calls go to
`passkey_api` = `https://member.pontardawerfc.com`. Its other connections
(auth.vesopa.com, Google and Apple sign-in, Firebase, FCM/APNs, Apple and
Google Wallet, Watch) are the Loyalty app's. On the iPhone the app takes no
payments (Dojo removed 2026-10-25); on Android membership checkout goes to the
club's Dojo page.

**The website** (`website/src/server.js`, Express, `PORT` default 5090 on the
Cloud box):

| Route it serves | What |
|---|---|
| `/`, `/club`, `/teams`, `/fixtures`, `/whats-on`, `/tickets`, `/news`, `/news/:slug`, `/clubhouse`, `/membership`, `/contact`, `/archive`, `/play` | pages |
| `/privacy`, `/cookies`, `/ordering-terms`, `/accessibility`, `/licences`, `/app/privacy`, `/app/privacy-choices`, `/app/terms`, `/app/help` | legal pages (the app and the stores link the `/app/*` ones) |
| `/app` | sends each phone to its store or test |
| `/menu` | 301 to menu.pontardawerfc.com |
| `POST /tickets/buy`, `GET /tickets/order` | ticket purchase through the back office |
| `/admin/*` | the news admin (logins in `data/users.json`) |
| `POST /api/ask` | the club AI helper |
| `/api/play` | Ponty Kicks online game (HTTP; a WebSocket on the same server) |
| `POST /dojo_test_webhook` | passes Dojo sandbox webhooks unchanged to the back office |
| `/.well-known/apple-app-site-association`, `/.well-known/assetlinks.json`, `/.well-known/security.txt`, `/sitemap.xml`, `/robots.txt`, `/llms.txt`, `/news/feed.xml`, `/site.webmanifest`, `/health` | machine files |

| The website connects to | Host | Direction | Authentication (names only) | Where |
|---|---|---|---|---|
| Back office menu and events | `MENU_API` (default `https://menu.vesopa.com`) `/api/public/dinein/venue/<slug>`, `/api/public/events/<slug>`, `.../checkout`, `.../orders/<id>`, `/api/public/events/ticket/<code>.svg` | site to back office | public API, venue `MENU_SLUG` | `src/venue_api.js` |
| Back office Dojo webhook | `BACKOFFICE_URL` (default `https://backoffice.vesopaepos.com`) `/api/webhooks/dojo/sandbox` | site to back office | Dojo's `dojo-signature` header, checked by the back office | `src/server.js` |
| WRU fixtures and results | `https://api.wru.wales` | site to WRU | none (`WRU_ORG_ID`, `WRU_OFF`) | `src/wru.js` |
| Google News RSS | news.google.com | site to Google | none (`AUTONEWS_OFF`) | `src/autonews.js` |
| AI helper | DeepSeek `api.deepseek.com`, Gemini `generativelanguage.googleapis.com` | site to provider | `DEEPSEEK_API_KEY`, `GEMINI_API_KEY`, `AI_DAILY_CAP_USD` | `src/helper.js`, `src/vesopa_ai.js` (copy of [shared/ai-client](../shared/README.md)) |
| App links | none | served | `APP_IOS_IDS`, `APP_ANDROID_LINKS` | `src/server.js` |
| Mail | info@pontardawerfc.com mailbox on the Cloud box (mail.pontardawerfc.com), forwards to info@vesopasoftware.com; SMTP2GO verified sender domain (2026-10-12) | box | mailbox password in the site's `.env` (never in git) | `website/scripts/mail-forward.sh`, `tool/pontardawe_mail_fix.py` |

Other settings in the site's `.env` on the box: `SITE_URL`, `MEMBERS_URL`,
`MENU_URL`, `LOG_DIR`, `DATA_DIR`, `SESSION_SECRET`, `ADMIN_SETUP_CODE`,
`ASSET_VERSION`, `VENUE_API_OFF`. See [website/README.md](website/README.md).

**Release connections** (from GitHub Actions or this PC): Google Play Developer
API (`tool/play_upload.py`, `PLAY_SERVICE_ACCOUNT_JSON` or
`Documents\Vesopa-Keys\play-service-account.json`), App Store Connect API
(`vesopa_loyalty/tool/app_store_connect.py`, `ASC_KEY_ID`, `ASC_ISSUER_ID`,
`ASC_KEY_P8`), Firebase (`PONTARDAWE_GOOGLE_SERVICES_JSON`,
`FIREBASE_IOS_API_KEY`), and SSH to the Cloud box for the website
(`tool/deploy_pontardawe_site.py` with `.env.claude`, or `deploy_club_site.py`
with `VESOPA_SSH_PASSWORD` in Actions).

## Structure

```
PontardaweRFC/
  venue.json                 slug, names, ids, colours, version/build, Google and Firebase ids,
                             android_sha256 (upload + Play signing), passkey_api, passkey_domains, app_links
  brand/crest.png            the club crest
  overlay/                   laid over the app at build time
    android/app/src/main/res/  launcher, adaptive, themed, notification icons, splash (drawable-*, mipmap-*)
    ios/Runner/Assets.xcassets/  AppIcon, LaunchImage
    ios/VesopaWatch/Assets.xcassets/  Watch icon
    assets/venue/            crest.png, header.webp, fonts/ (Montserrat, bundled as "VenueFont")
  store/
    listing.md               listing text, App Privacy answers
    play_console.md          every other Play Console answer (written 2026-10-12)
    play.json                what play_upload.py sends (package, words, track, release notes, pictures)
    app_store.json           what the iOS workflow types into App Store Connect
    play-icon-512.png, play-feature-graphic-1024x500.png, app-store-icon-1024.png
    screenshots/             android-phone, android-tablet-7, android-tablet-10, wear-os, iphone-6.9,
                             iphone-duo, ipad-13, watch-ultra, watch-series-10
    app-preview/             App Store preview and app film (mp4) and the scripts that made them (render.py, music.py, voice/)
    creative/                header.png, search.png
  website/                   pontardawerfc.com (see website/README.md)
    src/                     server.js, pages.js, layout.js, posts.js, admin*.js, autonews.js, wru.js,
                             venue_api.js, helper.js, vesopa_ai.js, match_card.js, news_card.js, game_rooms.js ...
    content/                 club.json, news.json, updates.json, archive.json, images, source/ (old site data)
    public/                  css, js, img, fonts, media
    scripts/                 remote-install.sh (box side), mail-forward.sh
    test/                    admin, autonews, game, site tests
    tool/                    make_images.py, import_archive.py, crop_instagram.py, extract_x_cache.py ...
    data/                    posts, uploads, logins (on the box; gitignored)
  build-android.ps1, build-android.cmd   Android build on the Windows PC
  build-ios.sh               iPhone build on a Mac
  InstagramScreenshots/, PontardaweRFC Research Screenshots/   reference pictures (committed)
  -- on this PC only, ignored by git --
  .env.dojolive              Pontardawe's live card account (never committed)
  FirebaseAndKeys/           keys and console screenshots the owner keeps beside the app
  google-services.json, GoogleService-Info.plist   Firebase config
  build/                     generated project (build/app) and outputs
```

## Build, run, test and release

### Android (Windows PC)

From the repository root in PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File PontardaweRFC\build-android.ps1
```

It writes `PontardaweRFC-<version>-<build>.aab` (for Play) and `.apk` (to
install directly) to `Desktop\Android-builds`. The first run also registers
the app in the Vesopa Firebase project and saves `PontardaweRFC\google-services.json`
(gitignored), which push notifications need. RELEASING.md also names
`cmd /c PontardaweRFC\build-android.cmd`, which writes the Wear OS bundle
(`-wear.aab`) as well.

Signed with the Vesopa upload key (`Documents\Vesopa-Keys\vesopa-upload.jks`,
through `vesopa_loyalty\android\key.properties` or
`MetricMembership\app\android\key.properties`).

On GitHub instead: Actions > **Android - venue app**, venue `PontardaweRFC`
([android-venue-app.yml](../.github/workflows/android-venue-app.yml)).
Uploads use `python tool/play_upload.py PontardaweRFC`.

**Play Console, first time:** Create app > "Pontardawe RFC", App, Free. Upload
the .aab to Internal testing first. Use `store/play-icon-512.png`,
`store/play-feature-graphic-1024x500.png` and the text in `store/listing.md`.
Data safety: email address, name, phone number (optional), approximate and
precise location (optional, only while the app is open), photos (optional
profile photo); nothing shared with third parties; data can be deleted from
Account in the app.

### iPhone (no Mac needed)

GitHub > Actions > "iOS - venue app" > Run workflow, venue `PontardaweRFC`.
It builds on GitHub's Mac. With the App Store Connect API key in the
"App Store Connect API" environment (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8; see the top
of `.github/workflows/ios-venue-app.yml`) it also:

- registers the App IDs (app and Watch app) with Push Notifications on,
- picks the next free build number, signs the app and uploads it,
- fills the App Store listing from `store/app_store.json` and uploads the
  screenshots in `store/screenshots/` (categories, age rating 4+, free, every
  country, copyright, review notes),
- waits for Apple to process the build, gives it to the internal TestFlight
  group (everyone on the App Store Connect team) and attaches it to the App
  Store version.

Nothing is sent for App Review. The run's summary lists what is left by hand:
the app record the very first time (Apple's API cannot create one; the run
says exactly what to type), App Privacy (answers in `store/listing.md`), and
a member account for Apple's reviewer (ASC_REVIEW_USER / ASC_REVIEW_PASSWORD,
plus ASC_REVIEW_PHONE, in the same environment).

From this PC: `python tool/github_ios_release.py --run-only` (also `--mode
check|full|listing|publish`, `--release manual|auto`, `--status`). Mode
`publish` submits the existing TestFlight build for App Review; it does not
rebuild, so run `full` first if `venue.json` changed.

### iPhone (Mac)

From the repository root:

```bash
bash PontardaweRFC/build-ios.sh
```

It makes the project, builds the archive (iPhone app with its Apple Watch
app) and opens it in Xcode's Organizer: Distribute App > App Store Connect >
Upload.

**First time:**

1. App Store Connect > Apps > + New App: iOS, name "Pontardawe RFC", bundle id
   `com.vesopaepos.pontardawerfc` (if it is not in the list yet, run the script
   once, open `PontardaweRFC/build/app/ios/Runner.xcworkspace`, and let Xcode's
   automatic signing (team G238FR2ZC9) create the App IDs for the app and
   `.watchkitapp`; tick Push Notifications on the app's App ID if Xcode asks).
2. Icon: `store/app-store-icon-1024.png` is already in the build.
3. Push notifications reach the app once the server knows its bundle id: add
   `APNS_TOPICS=pontardawe-rfc=com.vesopaepos.pontardawerfc` to the back
   office server's `.env` (the same APNs key works for every app on the team).

### A new release

Raise `build` in `venue.json` (and `version` when it is a release members
should notice), commit, then run the build script. To redraw the pictures
after a new crest: replace `brand/crest.png` and run
`python vesopa_loyalty/tool/make_venue_art.py PontardaweRFC` (needs Pillow).
Store screenshots: `python vesopa_loyalty/tool/make_store_screenshots.py PontardaweRFC`,
`make_watch_screenshots.py`, `make_wear_screenshots.py`.

**Do not release a new app build until the owner says so** (standing rule,
2026-11-19). Website and server-side changes are fine.

### The club website (pontardawerfc.com)

`website/` is the club's own site: history, teams, news, the clubhouse,
the live menu with ordering (to a table, or for collection), membership and
an AI helper. See [website/README.md](website/README.md). It is deployed with
`python tool/deploy_pontardawe_site.py`, which also puts the members' app on
member.pontardawerfc.com.

```bash
cd PontardaweRFC/website && npm install && npm test && npm run dev   # http://127.0.0.1:5090
python tool/deploy_pontardawe_site.py --check       # from the repository root: what it would do
python tool/deploy_pontardawe_site.py --site-only   # the site and its APK downloads only
```

Or GitHub Actions > **Club site**, club `PontardaweRFC`, mode `check` then
`site` ([club-site.yml](../.github/workflows/club-site.yml), runs
`tool/deploy_club_site.py`). Sign-in methods, auth files and Android passkey
fingerprints: `python tool/deploy_pontardawe_app.py` (`--apply`, `--auth`,
`--android-check`, `--android`). The whole order is in
[RELEASING.md](../RELEASING.md) sections 3 to 8.

## Status

- 2026-10-10: pontardawerfc.com and member.pontardawerfc.com live.
- 2026-10-12: Play Console answers written (`store/play_console.md`); Play
  signing fingerprints added by the owner (Google Sign-In fixed).
- 2026-10-23: the club's news admin and automatic news live.
- 2026-10-25: app 1.3.3 to 1.3.6: privacy, choices and terms on
  pontardawerfc.com; one pontardawerfc.com passkey for app and web; no Dojo in
  the iPhone app; Firebase phone codes with member.pontardawerfc.com as the
  auth domain; location and Change venue removed.
- 2026-11-03: iOS 1.3.7 (1.3.6 rebuilt and re-signed).
- 2026-11-06: **live on the App Store** (version 1.3.7, id6821217200); "Ready
  for Distribution" means live (answered in docs/OWNER-REQUESTS.md).
- 2026-11-07: App Store launch strip, band and news post deployed to
  pontardawerfc.com with `--site-only` (per notes of 2026-11-07; these changes
  are not in git, see What's left).
- 2026-11-19: deep links ready on the websites; the app side waits for the next build.
- 2026-11-22: tills, kitchen and display force-updated at the owner's request
  (the phone app not touched); later soft updates up to till 1.16.63 (2026-12-04).

## What's left

- [ ] **Standing rule: no new Pontardawe RFC app build or store release until the owner says so.** Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: owner.
- [ ] The App Store launch changes deployed on 2026-11-07 (gold launch strip `launchBar()` in layout.js, confetti band, Smart App Banner, `club.json` `ios_app` / `ios_app_id`, news post `pontardawe-rfc-app-now-on-the-app-store`, art in `public/img/app-store-launch*`) are not in git: `website/content/club.json` still has the TestFlight link and layout.js has no `launchBar`. A deploy from git would take them off the live site. Recover them from the live box into git before the next site deploy. Source: notes of 2026-11-07, checked against the code 2026-12-08. Waits on: code (and owner's OK to read the box).
- [ ] `vesopa_server/src/venue_looks.js` (`ios_app`) and `vesopa_server/test/member-web.test.js` still send member.pontardawerfc.com's App Store badge to TestFlight (`join/cWqDESsD`); change to the App Store link. Needs a back office deploy, so ask first. Source: notes of 2026-11-07, confirmed in the code 2026-12-08. Waits on: owner (OK to deploy), then code.
- [ ] Play Console > Deep links: set the web links member.pontardawerfc.com path `/.*` and pontardawerfc.com path `/app`. Source: docs/OWNER-REQUESTS.md, 2026-11-22. Waits on: owner.
- [ ] iPhone universal links (venue.json `app_links`) reach members only with the next app build. Source: docs/OWNER-REQUESTS.md, 2026-11-22. Waits on: owner's go-ahead for a build.
- [ ] Google Play: which track holds which build is not recorded here (play.json says `beta`; notes of 2026-10-12 said internal). Check with Android - venue app, mode `status`. Waits on: code (a read-only check).
- [ ] Membership tiers to show in the app: Vice President £40, Senior £25, Social £5, Youth £5. Per notes of 2026-10-23; not confirmed in the code. Waits on: code, then the owner's go-ahead for a build.
- [ ] Value of a point: 0.07p per point per Meirion; the owner was to confirm 7p or 0.07p. Per notes of 2026-10-15. Waits on: owner.
- [ ] News content left for the club: "What's happening at Pontardawe RFC" posted twice on 2026-10-25; the 2026-10-23 "Welcome to Pontardawe RFC" cover is an AI picture with a made-up crest and no alt text. Per notes of 2026-10-25. Waits on: the club.
- [ ] Split bill, Dojo reconnect, keyboard, gift card and receipt fixes on the tills (1.16.57 to 1.16.63): several "not yet tried at the club" (lounge till idle screen, gift card redeem with a real card, receipt logo on the club's printer); Nicky's keyboard video still to come. Source: docs/OWNER-REQUESTS.md, 2026-11-24 to 2026-12-04. Waits on: the club.
- [ ] Older manager's list items not confirmed fixed: event option under membership will not take a price; manager changing prices in the back office (maybe permissions); membership card usable straight away (8-day wait); only the first modifier shows. Source: docs/TASKS-2026-11-05.md, 2026-11-05. Waits on: the club to confirm, then code.
- [ ] Owner, later: the till's Lay out the room screen gets Rename room and Delete room once the back office has a full deploy (live server.js is behind git). Source: docs/OWNER-REQUESTS.md, 2026-11-30. Waits on: owner.
- [ ] Standing rule: update the club's tills, kitchen and display only when the owner asks (`tool/update_venue_versions.py`). Source: notes of 2026-10-20.
- [ ] Website menu or event checkout by card needs a separate Dojo online key: the live account in `.env.dojolive` is Paymentsense Connect (pay at counter only). Per notes of 2026-10-13. Waits on: owner and Dojo.

## Handover notes

### The opening

The phone's own splash shows the crest on club red (Android 12+, older Android
and the iPhone launch screen all draw it at the same 140pt). The app then picks
up from that exact picture: the crest rises and settles, a light passes across
it, a ring goes out, and PONTARDAWE RFC rises underneath with "Members' Club ·
Est. 1881". Once the club's branding is loaded the crest lifts away and the app
settles up into place (`vesopa_loyalty/lib/ui/venue_intro.dart`). Inside the
app the sign-in page assembles itself, the card and what is under it arrive in
turn, and the tabs fade through. Reduced-motion settings are respected.

### The look

In this app (and only here: the shared Store app and the web page keep the
back office's colours) everything is in the club's own palette from
`venue.json` and set in Montserrat (`overlay/assets/venue/fonts/`, bundled by
the generator as "VenueFont"). It follows the phone into dark mode: warm
white with club red in the light, near black with club red in the dark. The
sign-in page, the bar along the top and the membership card are club red with
slowly drifting light (`vesopa_loyalty/lib/data/venue_style.dart`); it stands
still when the phone asks for less motion. Dialogs, switches and spinners are
the iPhone's own on Apple devices.

### Signing in

Members can use an emailed code, email and password, a passkey, a texted
code, and Continue with Apple, Continue with Google, phone and passkey
buttons. Those four ARE Continue with Vesopa (there is no separate Vesopa
button), so the venue's "vesopa" method must stay on; each goes straight
there through auth.vesopa.com's `idp` hint. They are switched on in the back office
(Loyalty App > Sign-in) or by `python tool/deploy_pontardawe_app.py --apply`.

### Another club

Copy this folder, change `venue.json` and `brand/crest.png`, run
`make_venue_art.py` on it, and build. Nothing in `vesopa_loyalty/` changes.
(Loughor RFC was made this way: [LoughorRFC](../LoughorRFC/README.md).)

### Traps

- Passkeys: a new Play signing key or a new iOS app must be added to the club
  site's association files (`APP_IOS_IDS`, `APP_ANDROID_LINKS`) and to
  `android_sha256` in `venue.json` (both the upload key and Play's app signing
  key). Older passkeys made for member.pontardawerfc.com or loyalty.vesopa.com
  no longer match (per notes of 2026-10-25).
- The App Store and app legal pages are on pontardawerfc.com/app/*; Play
  Console's privacy URL cannot be set by API, so the owner sets it.
- The club's news lives only on the Cloud box (`data/posts.json`,
  `data/uploads/`); git has only the starting posts. Check the live site for
  "news looks wrong" reports.
- `build-android.ps1` looks for the Android SDK and Flutter under
  `C:\Users\azureuser\...` paths from the old PC as well as `%LOCALAPPDATA%`.
  Local Android builds on this PC need `JAVA_TOOL_OPTIONS` set to
  `-Djdk.net.unixdomain.tmpdir=<a plain folder>` (per notes, "Gradle loopback fix").
- The Firebase admin key `tool/play_upload.py` falls back to gets 403 from the
  Play Developer API; use a real Play service account (per notes of 2026-10-12).
- `store/play_console.md` holds the Play reviewer's test member sign-in; it is a
  test account only.
- The club's live card account (`.env.dojolive`) and the keys in
  `FirebaseAndKeys/` must never be committed (both are ignored by the root
  `.gitignore`).
