# Keys and certificates: where they live

Updated 2026-12-20. This file says **where** each key is and what it is for.
It never holds a value: no key, password or secret goes in this repository
(it is public). `.gitignore` refuses `*.p8`, `AuthKey_*`, `*.p12`,
`*.certSigningRequest` and `*.mobileprovision`.

Two places hold the real files:

- **Vesopa-Keys**: the owner's PC, `OneDrive\Documents\Vesopa-Keys\`, the
  master copy. Ask the owner for access.
- **The live Cloud box** (34.63.118.67), under `/etc/vesopa/`, owner
  `root:vesopasoftware`, mode `640`, so only root and the back office can read
  them. The back office reads them through paths in its `.env`
  (`/home/vesopasoftware/web/backoffice.vesopaepos.com/private/nodeapp/.env`,
  backed up as `/root/backoffice.env.bak-*` before each change).

## Apple (Team ID G238FR2ZC9, Vesopa Software Ltd)

| What | File | Vesopa-Keys | Live server | Used by |
| --- | --- | --- | --- | --- |
| Apple key **DUSFH297AN** "Vesopa Play MusicKit": Media Services (MusicKit) **and** Apple Push Notifications (APNs) | `AuthKey_DUSFH297AN.p8` | `AppleMusic\` | `/etc/vesopa/apple-music/` | Back office: `APPLE_MUSIC_KEY_ID`, `APPLE_MUSIC_TEAM_ID`, `APPLE_MUSIC_MEDIA_ID` (`media.com.vesopa.play`), `APPLE_MUSIC_PRIVATE_KEY_PATH` (Vesopa Play's Apple Music developer token, `src/play_apple.js`). **Firebase**: the owner uploaded it as the APNs Authentication Key for the Vesopa Go iOS app (2026-12-20), which lets Go notifications reach iPhones and iPads. Apple accepted it for push (tested with a dummy token: `BadDeviceToken`, not `InvalidProviderToken`). |
| Apple key **UX5DVJ787G** | `AuthKey_UX5DVJ787G.p8` | root | auth.vesopa.com `keys/` | Sign in with Apple (vesopa_auth). |
| Apple key **9F4XLFBJV2** | `AuthKey_9F4XLFBJV2.p8` | root | not on the server | App Store Connect / older use: check in Apple Developer > Keys before reusing. |
| Apple Push certificate for `com.vesopa.go` | `VesopaGo_aps.cer` (until 2028-01-19) | `AppleCertificates\` | `/etc/vesopa/apple-certs/` | **Not needed while the .p8 above is in Firebase.** A certificate is only half: its private key is in the Keychain of the Mac that made `CertificateSigningRequest.certSigningRequest` ("Vesopa Software Ltd Pass Key"). To make a `.p12`, export it from that Mac's Keychain (certificate + private key). |
| Website Push certificates `web.backoffice.vesopaepos.com`, `web.com.vesopa.go` | `*_website_aps_production.cer` | `AppleCertificates\` | `/etc/vesopa/apple-certs/` | Old Safari website push. Not used: the back office uses standard Web Push (VAPID). Same private-key note as above. |
| Wallet pass type certificates | `passes_and_oauth/*.cer` (public, tracked) | `passes_and_oauth\` | `/etc/vesopa/apple-wallet/` (.p12 + `APPLE_WALLET_*` in `.env`) | Apple Wallet passes. |

## Spotify (app "Vesopa Play", developer.spotify.com)

| What | Where | Notes |
| --- | --- | --- |
| Client ID | Server `.env` `SPOTIFY_CLIENT_ID`; also in Go's `lib/config/constants.dart` | Public by design (it names the app). |
| Client secret | Server `.env` `SPOTIFY_CLIENT_SECRET` only | Never in an app or in git. Rotate in the Spotify dashboard if it leaks. |
| Redirect URIs (must match exactly) | Spotify dashboard | `https://play.vesopa.com/spotify/oauth/callback` (main), `https://backoffice.vesopaepos.com/spotify/oauth/callback`, `vesopago://spotify-auth` (Go sign-in sheet), `vesopago://spotify-sdk` (Go Spotify SDK), `http://127.0.0.1:8888/spotify/callback` (developer PC). |
| Android packages | Spotify dashboard | `com.vesopa.go` with the Play app-signing SHA-1 **and** the upload-key SHA-1 (`9D:4A:0C:…:3F:82`, from `vesopa-upload.jks`). |
| iOS bundle ID | Spotify dashboard | `com.vesopa.go`. |
| Spotify Soloist key | Back office › Vesopa Play (Music), sealed per venue | Each venue makes its own at developer.spotify.com/dashboard/soloist. |

## Firebase (project "Vesopa")

- Vesopa Go iOS app: the APNs Authentication Key is `DUSFH297AN` (see above).
- The service account for sending (`FCM_*` / `FIREBASE_SERVICE_ACCOUNT_JSON`) is in the server `.env` and the GitHub secrets.

## Vesopa Reader

| What | File | Where | Used by |
| --- | --- | --- | --- |
| Firmware signing key (P-256): a reader installs only what it signed | `vesopa-reader-firmware-signing.pem` | Vesopa-Keys `VesopaReaderFirmware\`; GitHub environment "App Store Connect API", secret `READER_FIRMWARE_SIGNING_KEY`. Never on a server | `tool/release_firmware.py`, the workflow "Vesopa Reader - sign a release". Its public half is in `ota_sign.h` and `src/reader_firmware.js`. Lost: every reader needs one USB update |
| Google Smart Tap (version 2, Collector ID 55414480) and Apple Wallet NFC reader keys | none | The live server's `.env` only (`GOOGLE_SMART_TAP_KEY`, `APPLE_WALLET_NFC_READER_KEY`) | `src/reader_smart_tap.js`, `src/reader_apple_pass.js`, Vesopa Go |

## Adding a new key

1. Put the file in Vesopa-Keys.
2. Copy it to `/etc/vesopa/<area>/` with `install -m 640 -o root -g vesopasoftware`.
3. Back up the back office `.env`, then add the path variable (never the key itself).
4. Add a row to this file.
