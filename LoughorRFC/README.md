# Loughor RFC

The club's website (loughorrfc.site) and its own members' app, made the same
way as Pontardawe RFC's (`PontardaweRFC/`).

The members' app is the Vesopa Loyalty app (`vesopa_loyalty/`) built for one
venue, `loughor-rfc` (office 99 in the back office). Members of Loughor RFC
(est. 1882) use it on Android phones, Wear OS watches, iPhones and Apple
Watches, and on the web at member.loughorrfc.site. The club's editors write the
website's news at loughorrfc.site/admin.

| | |
|---|---|
| Android package / iOS bundle id | `com.vesopaepos.loughorrfc` (Apple Watch: `com.vesopaepos.loughorrfc.watchkitapp`) |
| App name | Loughor RFC |
| Version | **1.1.1, build 1** (`venue.json`); watch versionCode fixed at **10015** (`wear_version_code`) |
| App Store | Apple ID 6836592429, SKU LoughorRFC; on TestFlight (public link https://testflight.apple.com/join/tegkU2kN), not on the App Store |
| Google Play | open testing (`beta`) for the phone, Wear OS tracks for the watch (see Status); test link https://play.google.com/apps/testing/com.vesopaepos.loughorrfc |
| Websites | https://loughorrfc.site (club site, Node, `website/`), https://member.loughorrfc.site (members' web app, served by the back office) |
| Mail | info@loughorrfc.site and contact@loughorrfc.site (forward to info@vesopasoftware.com); Vesopa accounts info@loughorrfc.site and loughorrfc@vesopa.com |

| | |
|---|---|
| `brand/crest.png` | the club's crest, exactly as the club supplied it (`crest-original.jpeg`). Everything below is drawn from it; it is never redrawn or recoloured |
| `venue.json` | slug `loughor-rfc`, names, `com.vesopaepos.loughorrfc`, colours (from the crest), version and build |
| `overlay/` | app icons, splash and Watch icon, by `vesopa_loyalty/tool/make_venue_art.py LoughorRFC` |
| `store/` | Play and App Store listings, icons and feature graphic (`listing.md`) |
| `website/` | loughorrfc.site: Node, from Pontardawe's site; `npm test` |

Colours, from the crest: royal blue `#1238A8`, deep `#071A52`, glow `#2F62E0`,
gold `#F5C518`, with the crest's green and white.

## How it fits with the other Vesopa apps

- `vesopa_loyalty/tool/make_venue_app.py LoughorRFC` makes the app in
  `build/app/` (gitignored) from `vesopa_loyalty/` plus this folder, on every
  build. A fix to the Loyalty app reaches this app on its next build.
- **Back office** (`vesopa_server`): the app's data (`/loyalty/v1/...`), the
  members' site on member.loughorrfc.site (`LOYALTY_VENUE_HOSTS`, the club's look
  and store badges in `src/venue_looks.js`), the venue "Loughor RFC" (office 99)
  with demo data and the review member, the menu and orders, push, and the
  Wallet cards. `backoffice.json` is the venue's starter data (tax rates,
  departments, groups, products), added once by `tool/club_venue.js` only where
  the venue has none.
- **Wallet**: Apple Wallet cards signed with Vesopa's pass certificates
  ([passes_and_oauth](../passes_and_oauth/README.md)); Google Wallet classes
  `com.loughorrfc.loyalty` and `com.loughorrfc.customers`, issuer Vesopa
  Software Ltd (`BCR2DN6D3LQ5NWRK`). Pictures by `brand/make_wallet_art.py`.
- **Vesopa Go** reads the members' card by NFC from the Android and Wear OS
  apps (`venue.json` `nfc: true`), Go 1.2.70.
- **auth.vesopa.com**: Continue with Vesopa; store account deletion at
  https://auth.vesopa.com/delete-account/loughor-rfc.

## APIs and connections

**The app** calls the back office at `https://loyalty.vesopa.com` with every
`/loyalty/v1/...` endpoint listed in
[vesopa_loyalty/README.md](../vesopa_loyalty/README.md); passkey calls go to
`passkey_api` = `https://member.loughorrfc.site` (passkey domains `vesopa.com`,
`loughorrfc.site`). Its other connections (auth.vesopa.com, Google and Apple
sign-in, Firebase project `vesopa` with auth domain member.loughorrfc.site,
FCM/APNs, Apple and Google Wallet, Watch) are the Loyalty app's. Google Wallet
on Android links a Google account first (`POST /loyalty/v1/me/google`); Google
calls back to https://backoffice.vesopaepos.com/wallet/google/callback
(`vesopa_server/src/wallet_google_state.js`).

**The website** (`website/src/server.js`, Express, `PORT` default 5090 on the
Cloud box) serves the same kinds of routes as pontardawerfc.com: pages (`/`,
`/club`, `/teams`, `/fixtures`, `/whats-on`, `/tickets`, `/news`,
`/news/:slug`, `/clubhouse`, `/membership`, `/contact`), legal pages
(`/privacy`, `/cookies`, `/ordering-terms`, `/accessibility`, `/licences`,
`/app/privacy`, `/app/privacy-choices`, `/app/terms`, `/app/help`), `/app`
(sends each phone to its test), `/menu` (redirect), `POST /tickets/buy`,
`/tickets/order`, `/admin/*`, `POST /api/ask`, `POST /dojo_test_webhook`, and
the machine files (`/.well-known/apple-app-site-association`,
`/.well-known/assetlinks.json`, `/.well-known/security.txt`, `/sitemap.xml`,
`/robots.txt`, `/llms.txt`, `/news/feed.xml`, `/site.webmanifest`, `/health`).
There is no game (`/play` redirects).

| The website connects to | Host | Direction | Authentication (names only) | Where |
|---|---|---|---|---|
| Back office menu and events | `MENU_API` (default `https://menu.vesopa.com`) `/api/public/dinein/venue/<slug>`, `/api/public/events/<slug>/...` | site to back office | public API, `MENU_SLUG=loughor-rfc` | `src/venue_api.js` |
| Back office Dojo webhook | `BACKOFFICE_URL` `/api/webhooks/dojo/sandbox` | site to back office | `dojo-signature` header, checked by the back office | `src/server.js` |
| WRU fixtures | `https://api.wru.wales` | site to WRU | none (`WRU_ORG_ID`, else found by name; `WRU_OFF`) | `src/wru.js` |
| Google News RSS | news.google.com | site to Google | none (`AUTONEWS_OFF`) | `src/autonews.js` |
| AI helper | DeepSeek, Gemini | site to provider | `DEEPSEEK_API_KEY`, `GEMINI_API_KEY`, `AI_DAILY_CAP_USD` | `src/helper.js`, `src/vesopa_ai.js` |
| App links | none | served | `APP_IOS_IDS`, `APP_ANDROID_LINKS` | `src/server.js` |
| Mail | info@loughorrfc.site mailbox on the Cloud box, forwarding to info@vesopasoftware.com | box | set up by the Club site workflow | `website/scripts/mail-forward.sh`, `tool/deploy_club_site.py` |

**Release connections**: Google Play Developer API (`tool/play_upload.py`,
`tool/play_signing.py`; `PLAY_SERVICE_ACCOUNT_JSON`), App Store Connect API
(`vesopa_loyalty/tool/app_store_connect.py`; `ASC_KEY_ID`, `ASC_ISSUER_ID`,
`ASC_KEY_P8`), Firebase (`FIREBASE_SERVICE_ACCOUNT_JSON`;
`vesopa_loyalty/tool/firebase_android_app.py`, `firebase_ios_app.py`), Google
Wallet API (classes made by the Club site workflow with the Wallet service
account), and SSH to the Cloud box (`VESOPA_SSH_PASSWORD`;
`LOUGHOR_ACCOUNT_PASSWORD` for the club's accounts and mailbox). All are
GitHub secrets in the "App Store Connect API" environment.

## Structure

```
LoughorRFC/
  venue.json                 slug, names, ids, App Store id and SKU, version/build, wear_version_code,
                             colours (with gold), nfc, Google and Firebase ids (several still empty),
                             passkey_api, passkey_domains, app_links
  backoffice.json            starter data for the venue (tax rates, departments, groups, products)
  brand/
    crest-original.jpeg      the club's file, as supplied
    crest.png, crest-square.png, crest-circle.png   cut-outs drawn from it
    make_crest_cutouts.py    peels the dark rim and glow off the crest (2026-11-20)
    make_wallet_art.py       Apple strip and Google hero/banner (Villa Field on a match night)
  overlay/
    android/                 launcher, splash and notification icons (phone and Wear OS)
    ios/Runner/, ios/VesopaWatch/   AppIcon, LaunchImage, Watch icon
    assets/venue/            crest and fonts for the app
  store/
    listing.md               listing text, store addresses, App Privacy answers
    play.json, app_store.json   what the workflows type into Play Console and App Store Connect
    play-icon-512.png, play-feature-graphic-1024x500.png, app-store-icon-1024.png
    screenshots/             android-phone, android-tablet-7, android-tablet-10, wear-os, iphone-6.9,
                             iphone-duo, ipad-13, watch-ultra, watch-series-10
    creative/                header.png, search.png
    wallet/passes-preview.png   the redesigned Wallet cards
  website/                   loughorrfc.site (see website/README.md)
    src/                     server.js, pages.js, layout.js (appStrip), legal.js, posts.js, admin*.js,
                             autonews.js, wru.js, venue_api.js, helper.js, vesopa_ai.js, match_card.js, news_card.js
    content/                 club.json, news.json, updates.json, images.json
    public/                  css, js, img, fonts
    scripts/                 remote-install.sh, mail-forward.sh
    test/                    admin, autonews, site tests
    tool/                    make_images.py, fonts
    data/                    posts, uploads, logins (on the box; gitignored)
  -- ignored by git --
  build/, google-services.json, GoogleService-Info.plist, FirebaseAndAuthAndEnv/
```

## Build, run, test and release

### Shipping

- Website, member.loughorrfc.site, info@ and contact@ forwarding (to
  info@vesopasoftware.com) and the club's venue in the back office:
  GitHub Actions > **Club site** > LoughorRFC (`check` first, then `site`).
- Apps: the venue app workflows with `venue: LoughorRFC`.

In detail:

```bash
cd LoughorRFC/website && npm install && npm test && npm run dev   # http://127.0.0.1:5090
python tool/deploy_club_site.py LoughorRFC check    # what the Club site workflow runs (needs SSH)
```

- **Club site** ([club-site.yml](../.github/workflows/club-site.yml)): tests
  the site, then `tool/deploy_club_site.py LoughorRFC <check|site>`: the site,
  member.loughorrfc.site, mail forwarding, the back-office venue with starter
  data, review member and Wallet card, Google Wallet pass classes, Vesopa
  accounts and the club's mailbox.
- **Android - venue app** ([android-venue-app.yml](../.github/workflows/android-venue-app.yml)),
  venue `LoughorRFC`: mode `full` / `build` / `listing` / `status` / `promote`
  / `halt`; part `all` / `apps` / `phone` / `wear`; track; `wear_version_code`;
  `draft`. Every bundle goes up with its native debug symbols
  (`<bundle>-symbols.zip`).
- **iOS - venue app** ([ios-venue-app.yml](../.github/workflows/ios-venue-app.yml)),
  venue `LoughorRFC`: builds on the `xcode-27` runner with the newest stable
  Xcode, fetches `GoogleService-Info.plist` from Firebase
  (`firebase_ios_app.py`), uploads to TestFlight and its external groups.
- Pictures: `python vesopa_loyalty/tool/make_venue_art.py LoughorRFC`;
  screenshots: `make_store_screenshots.py`, `make_watch_screenshots.py`,
  `make_wear_screenshots.py` (all in `vesopa_loyalty/tool/`).
- See also [RELEASING.md](../RELEASING.md).

### Release rules (owner, in order; the later ones win)

- 2026-11-19: phone releases go to Play **open testing** (`beta`) and the watch
  to `wear:beta`; never upload or promote to `internal`, `alpha`,
  `wear:internal` or wear closed testing. iPhone builds go to TestFlight and its
  external groups.
- 2026-11-26: publish the Wear OS app only (no new phone release); the owner
  promotes the watch app to the Wear OS release track.
- 2026-11-27: "Wear OS publish to internal testing for now", version 1.1.0;
  nothing to Wear OS open testing or production until the owner says.
- Later on 2026-11-27: "release the both Android and wear os app to the open
  testing": phone and watch 1.1.0 to open testing (part `apps`, track `beta`).
- 2026-11-27: Loughor 1.1.1 Wear OS built with mode `build` (signed, nothing
  sent to Play) for the owner to upload the `.aab` himself.
- 2026-11-27: watch versionCode by hand, chosen **10015**, kept in
  `venue.json` `wear_version_code` and uploaded to Wear OS open testing.

## Status

- 2026-11-19: loughorrfc.site (brand new design, "Heritage programme", opening
  animation) and member.loughorrfc.site live; mail info@ and contact@ live;
  back office venue (office 99) with every module, demo data and the review
  member; Vesopa accounts and mailbox done; Google Wallet classes
  `com.loughorrfc.loyalty` and `com.loughorrfc.customers` made with Smart Tap
  and callbacks (loyalty class approved; customers class under Google's review);
  deep links ready on the websites; iOS 1.0.0 on TestFlight; Android 1.0.0 on
  open testing.
- 2026-11-20: crest cut-outs without the dark rim; dark-mode iPhone icon is the
  club's square crest; TestFlight and Google Play links at the top of
  loughorrfc.site; Wallet passes redesigned (`store/wallet/passes-preview.png`);
  Android 1.0.0 (6) and (7) on `beta` and `wear:beta`, completed after the owner
  re-enabled the paused track; iOS 1.0.0 (4) sent to Beta App Review.
- 2026-11-27: Play holds watch versionCode 1000013 on Wear OS production and
  1000012 on Wear OS open testing; 10015 uploaded to Wear OS open testing; phone
  and watch 1.1.0 to open testing; 1.1.1 watch bundle built for the owner.
  `tool/play_upload.py` now prints Google's own review state of each release.
- Check track state any time: Android - venue app, mode `status`.

## What's left

- [ ] **Raise or remove `wear_version_code` 10015 in `venue.json` before the next watch build**: Play never takes a code twice. Watches that already have 1000013 (production) or 1000012 (open testing) do not move down to 10015. Source: docs/OWNER-REQUESTS.md, 2026-11-27. Waits on: code, at the next watch build.
- [ ] Follow the newest release rule above (2026-11-27: phone and watch to open testing; never internal or closed). Confirm with the owner before the next release which rule applies. Source: docs/OWNER-REQUESTS.md. Waits on: owner.
- [ ] Upload the signed Loughor 1.1.1 Wear OS bundle (`LoughorRFC-1.1.1-<n>-wear.aab` and its symbols zip, from the workflow run's artifact) in Play Console. Source: docs/OWNER-REQUESTS.md, 2026-11-27. Not confirmed done. Waits on: owner.
- [ ] Google Wallet: ask Google Wallet support (Pay & Wallet Console > Support) to enable discoverable programmes for issuer Vesopa Software Ltd, then re-run Club site. Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: owner, then Google.
- [ ] Google Wallet customers class `com.loughorrfc.customers` under Google's review. Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: Google.
- [ ] Move the Google Wallet links and homepage from loughorrfc.site (temporary) to loughorrfc.com before the final release. Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: owner (domain), then code.
- [ ] Store links in Play Console: account deletion https://auth.vesopa.com/delete-account/loughor-rfc, privacy https://loughorrfc.site/app/privacy, terms and trader link https://loughorrfc.site/app/terms (Play's API cannot set them). Source: docs/OWNER-REQUESTS.md, "in progress". Waits on: owner.
- [ ] Google sign-in sheet on iPhone/iPad: the app has no iOS Google client for Loughor. Add one in Google Cloud and set `venue.json` `google_ios_client_id`. Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: owner (Google Cloud), then code.
- [ ] Deep links (member.loughorrfc.site and loughorrfc.site/app) and the Google Wallet account link reach members only with the next Loughor app build. Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: the next build.
- [ ] Smart Tap "hold near reader" for Google Wallet: the owner adds a Smart Tap authentication key in the Google Pay & Wallet Console (gives a Collector ID) and buys a Google-certified Smart Tap reader. Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: owner.
- [ ] Apple Wallet NFC on the membership and loyalty cards: the owner asks Apple for NFC pass certificates and gets a VAS reader (`APPLE_WALLET_NFC_KEY`). iPhone shows the QR meanwhile. Source: docs/OWNER-REQUESTS.md, 2026-11-19. Waits on: owner, then Apple.
- [ ] Mail from outside to loughorrfc@vesopa.com arrives only once vesopa.com's MX points at Vesopa Cloud. Source: docs/OWNER-REQUESTS.md, 2026-11-19 (vesopa.com mail routing changed on 2026-11-08 per notes; not rechecked). Waits on: owner.
- [ ] Social posts about the app (Facebook, Instagram, Threads, LinkedIn, X) are drafts in `documents/social/loughor-rfc-app/`. The owner approves and posts them. Source: docs/OWNER-REQUESTS.md, 2026-11-25. Waits on: owner.
- [ ] App Store: the app is on TestFlight only. Publishing needs App Privacy answered by hand (answers in `store/listing.md`) and the owner's go-ahead. Not requested yet in docs/OWNER-REQUESTS.md. Waits on: owner.
- [ ] `venue.json` still has empty `vesopa_client_id`, `google_ios_client_id`, `android_sha256`, `firebase_android_app`, `firebase_ios_app_id`; the builds fill some at run time (Firebase from the console, Android fingerprints from Play by `tool/play_signing.py`). Confirm which must be set before an App Store or production release. Source: `venue.json`, checked 2026-12-08. Waits on: code.
- [ ] [website/README.md](website/README.md) was copied from Pontardawe's and has wrong facts: it names `tool/deploy_loughor_site.py`, `tool/loughor_menu.py` and `tool/loughor_mail_fix.py` (none exist; the deploy is `tool/deploy_club_site.py` / Club site), WRU "organisation 165" (Pontardawe's; Loughor uses `WRU_ORG_ID` or a lookup by name), the old site "loughorrfc.com" and Companies House 13489973 (not checked), "X posts" and a verified SMTP2GO domain on 2026-10-12 (the list below says it is still needed). Source: checked 2026-12-08. Waits on: code.

### Still needed from the owner, once

- Google Play Console: create the app `com.vesopaepos.loughorrfc` (Play's API cannot create an app).
- App Store Connect: create the app record for `com.vesopaepos.loughorrfc`.
- SMTP2GO: verify the domain loughorrfc.site so forwarded mail can leave From it.
- A reviewer member account for store review (see `store/listing.md`).

Progress on that list (from docs/OWNER-REQUESTS.md): the Play app exists (open
testing since 2026-11-19); the App Store record exists (Apple ID 6836592429,
2026-11-19); the review member test@test.com is in the back office (done). The
SMTP2GO domain check is not recorded anywhere: still to confirm.

## Handover notes

- Branding: keep the club's own branding. Use the crest exactly as the club
  supplied it. Never draw, redraw or AI-generate a club crest, and never draw
  another club's badge (standing rule). The social post backgrounds were made
  by Gemini with no text, logos or crests; the crest is the club's own file.
- The website must look nothing like Pontardawe's (owner, 2026-11-19).
- Wear OS tracks on Play are internal, open and production (no closed). A new
  form factor's first release is reviewed on its own, up to a few days. If a
  release shows "not published", check Play Console > Publishing overview for
  "Ready to publish" (managed publishing) or "In review".
- A promote onto the track that already holds the code changes nothing (the
  2026-11-27 morning attempt); `tool/play_upload.py` now stops and says so.
- Play keeps every release of a never-published app as a draft until the owner
  rolls out the first one in Play Console.
- Google Wallet: the class ids are `com.loughorrfc.*`; image addresses are
  versioned (`?v=2`) so Google fetches new pictures. "Update request URL" is
  deprecated by Google, so none is set.
- The Wear OS module lets Flutter apply the Kotlin plugin (2026-11-27). The
  remaining "Deprecated 'org.jetbrains.kotlin.android' plugin usage" and
  "android.builtInKotlin=false is deprecated" warnings come from Flutter's own
  template and plugins.
