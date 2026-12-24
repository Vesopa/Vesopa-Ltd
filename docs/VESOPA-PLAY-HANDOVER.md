# Vesopa Play and related work: done and left (2026-12-20)

For the team picking this up. Owner requests are also in
[OWNER-REQUESTS.md](OWNER-REQUESTS.md) under "Vesopa Play". Keys:
[KEYS-AND-CERTIFICATES.md](KEYS-AND-CERTIFICATES.md).

## Done

### Live now
- **play.vesopa.com**: Vesopa wordmark + Play, favicon/icons/manifest, share
  banner (`public/play-assets/brand/og-play.png`), Connect with Spotify
  (official green logo on black), Apple Music icon and "Listen on Apple
  Music" badge, Apple Music web player (`/player`). Hestia: NodeJS proxy
  template + `nodeapp.conf` copied from menu.vesopa.com (port 20005).
- **Back office › Vesopa Play (Music)** (`/music`, laid out like Xero):
  connect Spotify / Apple Music, on/off per venue, favourite speakers, now
  playing, Soloist key. Permissions `play.music`, `play.music.connect`.
- **Server** `src/play.js`, `play_spotify.js`, `play_apple.js`,
  `play_site.js`; till routes `/till/play/...`; in-app sign-in finish route.
  Live `server.js`/`app.js`/`index.html`/`v2.js`/permissions were **patched**
  (live differs from main: see the memory note "Back office live ≠ main").
- **Keys**: Spotify + Apple Music in the live `.env`; MusicKit/APNs key in
  `/etc/vesopa/apple-music/`; Apple certificates in `/etc/vesopa/apple-certs/`.
- **iOS notifications for Go**: cause found (6 iPhones/iPads registered, 0
  ever delivered: Firebase had no APNs key). Owner uploaded key DUSFH297AN
  (now with APNs) to Firebase on 2026-12-20; Apple accepts it.
  **Still to confirm** that a real notification arrives (query below).
- **Released**: Go 1.2.98 and 1.2.99 (Play open testing + TestFlight),
  EPOS 1.16.78 (admin Downloads, unsigned).

### In main, not released
- **Go 1.3.0**: Connect with Spotify inside the app; Play on this device
  (`spotify_sdk` 4.3.4); Apple Music inside the app on iPhone/iPad
  (`GoAppleMusic` in `ios/Runner/AppDelegate.swift`); Android "Vesopa Play"
  media notification (`audio_service`, own channel `com.vesopa.go.play`);
  Music | Videos with picture-in-picture (`better_player_plus`); speakers and
  search in bottom sheets; song slider; instant volume buttons; now-playing
  pop-up; Settings on iPad: "TVs, music and network" at the top.
- **EPOS 1.16.79**: Sign in on this till, song slider, instant volume buttons,
  "Use this till as a speaker" (Spotify Soloist, downloaded from Spotify).
- **Server**: `/api/display/adverts` also accepts till/Go tokens (for Videos).
  **Not deployed yet.**

## Left

1. **Release** (owner says when): deploy `src/display_adverts.js` (patch-free:
   the file matches main except this change, check first); run go-android.yml
   (mode full, track beta) and go-ios.yml; build EPOS 1.16.79 on the PC
   (`E:\vt`, `tool/build-installers.ps1 -Apps till -NoSign -AllowUnsigned
   -Publish`, signing still blocked by the Entra app).
2. **Confirm iOS push**: after the next Go notification,
   `SELECT platform, SUM(last_ok_at IS NOT NULL) FROM bo_push_devices WHERE app='go' GROUP BY platform`
   should show iOS deliveries.
3. **Orders not reaching the TV Kitchen, and the remote**: reported
   2026-12-20, **not investigated yet**. Start with: the Go Kitchen mode on
   the TV (is it signed in, which venue, LAN link vs server), the kitchen
   print queue (memory "Go orders on till paper"), and `pm2 logs
   backoffice.vesopaepos.com` around an order. The remote:
   `lib/remote/remote_page.dart` (NSD discovery `_vesopago._tcp`, needs the
   same Wi-Fi).
4. **Windows till "SDK"**: Spotify has no Windows sign-in SDK; the till uses
   Spotify Soloist (official headless Spotify, already in EPOS) as its speaker
   and opens Spotify's/Apple's sign-in pages in the browser. A built-in Apple
   Music player on the till needs WebView2 (`webview_windows`, commented out
   in `vesopa_epos/pubspec.yaml` because of its CMake/NuGet step) running
   MusicKit JS. Doable; not done.
5. **Apple TV**: Flutter has no official tvOS support. Options: (a) a small
   native SwiftUI tvOS app (Kitchen / customer display / remote target) that
   talks to the same back office endpoints; (b) AirPlay the iPad's display
   to an Apple TV (works today). Needs an owner decision.
6. **Chromecast**: owner wants it next (cost accepted). Plan: Google Cast
   sender in Go (Android/iOS), audio-only devices ticked in the Cast console.
7. **Apple Music videos**: only MusicKit JS plays them: add `music-videos`
   to the play.vesopa.com player search.
8. **Till now-playing pop-up** (Go has it).
9. Spotify **Business access**: still Personal tier; only accounts listed in
   the dashboard's User Management can sign in. Spotify's Developer Policy
   III.10 bars public playing in bars/restaurants: owner's decision on record.
