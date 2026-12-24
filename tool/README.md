# tool

The repository's working scripts: about 205 files (195 Python, 4 shell, 1
PowerShell, 1 JavaScript, and the folders `fonts/`, `noreply_mail/`,
`pdf-fill/`). They deploy code to the live servers, release the Windows apps,
upload the phone apps to Google Play and App Store Connect, set up venues,
mail and payment keys, sync shared code between apps, and drive real browsers
to photograph and test the live sites. Developers and Claude sessions run them
from the repository root on the owner's PC, and several GitHub Actions
workflows call them. Most server scripts read the server login from
`.env.claude` or `.env.claude-tools` at the repository root (gitignored, never
committed). There is no version number; each script's docstring says what it
does and when it was made.

## How it fits with the other Vesopa apps

The scripts touch every part of Vesopa: the back office (`vesopa_server`,
backoffice.vesopaepos.com, loyalty.vesopa.com, menu.vesopa.com), admin
(`vesopa_admin`, admin.vesopa.com), sign-in (`vesopa_auth`, auth.vesopa.com),
Vesopa Cloud (`vesopa_hosting`, cloud.vesopa.com, the Hestia box), the websites
(`vesopa_web` vesopaepos.com, `vesopasoftware` vesopasoftware.com, the club
sites), the Windows apps (`vesopa_epos`, kitchen, display, Express, Loyalty)
and the phone apps (`vesopa_loyalty` and the club apps, `vesopa_go`).

Workflows that call scripts in this folder:

| Workflow | Scripts |
|---|---|
| `windows-till-release.yml` (Windows - till release) | `build-installers.ps1`, `publish_installers.py`, `ci_find_signing.py`, `ci_pick_secrets.sh`, `ci_use_pair.sh` |
| `android-venue-app.yml` (Android - venue app) | `play_upload.py` (plus `vesopa_loyalty/tool/make_venue_app.py`, `firebase_android_app.py`) |
| `go-android.yml` (Go - Android) | `play_upload.py` (plus `vesopa_go/tool/assetlinks.py`, `vesopa_go/tool/publish_install.py`) |
| `club-site.yml` (Club site) | `deploy_club_site.py`, `google_api_enable.py` (and `club_venue.js`, uploaded by it) |
| `backoffice-patch.yml` (Back office - patch) | `deploy_memberships.py`, `update_venue_versions.py`, `migrate_old_box.py` (plus `vesopa_server/tool/*.js`) |
| `admin-code.yml` | `deploy_admin_files.py` |
| `vesopasoftware-site.yml` | `deploy_vesopasoftware_files.py` |
| `print-profile-cert.yml` | `print_profile_cert.py` |

Note: `publish_install.py` (Go builds on go.vesopa.com/install) lives in
`vesopa_go/tool/`, not here. The release order for people is in
[RELEASING.md](../RELEASING.md).

## APIs and connections

| Group | Talks to | How it authenticates (names only, never values) |
|---|---|---|
| Server deploys, SSH helpers, venue setup, mail set-up, payment key installs | SSH (paramiko, through `.claude/skills/vesopa-ops/scripts/vesopa_ssh.py`) to the Vesopa Cloud / Hestia box that runs the back office, admin, auth, cloud.vesopa.com, vesopasoftware.com, vesopaepos.com and the club sites; `pm2` per Hestia user; MySQL on the box | `VESOPA_SSH_HOST`, `VESOPA_SSH_PASSWORD` (and `VESOPA_SERVER_SSH`, `VESOPA_SERVER_IP`) from `.env.claude-tools` or `.env.claude`; in Actions `VESOPA_SSH_PASSWORD` via `SSH_ASKPASS`. `auth_ssh.py`, `cloud_ssh.py`, `panel_ssh.py` wrap it |
| Health checks after deploys | HTTPS `/health`, `/healthz` on each site | none |
| Google Play (`play_upload.py`, `play_check.py`, `play_signing.py`) | Google Play Developer API (androidpublisher v3) | a service account: `PLAY_SERVICE_ACCOUNT_JSON`, else `Documents\Vesopa-Keys\play-service-account.json`, else `firebase-adminsdk-vesopa.json` (which gets 403 without Play Console rights) |
| App Store (`github_ios_release.py`) | GitHub REST API (sets the `FIREBASE_IOS_API_KEY` environment secret, starts "iOS - venue app"); App Store Connect itself is reached by `vesopa_loyalty/tool/app_store_connect.py` in the workflow | GitHub token from Git Credential Manager (`git credential fill`); in Actions `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` |
| Google Cloud (`google_api_enable.py`) | Service Usage API in the service account's project (switches on the Wallet API) | the service account JSON |
| Windows installers (`build-installers.ps1`, `publish_installers.py`) | Azure Trusted (Artifact) Signing; then SSH to the box beside admin.vesopa.com (`vesopa_admin/scripts/add-release.js`) | `TRUSTED_SIGNING_ENDPOINT`, `TRUSTED_SIGNING_ACCOUNT`, `TRUSTED_SIGNING_PROFILE`, `AZURE_TENANT_ID`, `AZURE_CLIENT_ID`, `AZURE_CLIENT_SECRET`; SSH as above |
| Microsoft Store (`release_*.py`, `publish_memberships.py`) | Partner Center submission API through `ms-store-submission-client` (`stage.js`, `commit.js`) | `MS_STORE_TENANT_ID`, `MS_STORE_CLIENT_ID`, `MS_STORE_CLIENT_SECRET` in that folder's `.env` |
| CI secret pickers (`ci_*`) | Microsoft Entra token endpoint (tests which secret pair works); Azure Trusted Signing | the GitHub secrets named in `windows-till-release.yml` |
| Payment keys (`install_*`, `stripe_*`, `deploy_vesopa_dojo.py`, `set_pontardawe_card_account.py`) | Stripe API, Dojo API, Teya, Barclaycard Smartpay Fuse (to test keys), then the back office `.env` over SSH | files `.env.stripe` (`STRIPE_*`), `.env.dojo-demo` (`DOJO_ONLINE_DEMO_KEY`), `.env.dojo-vesopa`, `.env.pontardawe-dojo`, `PontardaweRFC/.env.dojolive`, `.env.teya` (`TEYA_*`), `.env.barclaycard` (`BARCLAYCARD_SANDBOX_*`); all gitignored |
| Apple Wallet (`install_wallet_certs.py`) | SSH; copies the signing material from `passes_and_oauth/` | the Pass Key `.p12` password from the local env file, never printed |
| Mail (`route-*`, `allow-external-mx-senders.py`, `smtp2go_relay_check.py`, `mail_login_test.py`, `mailbox_check.py`, `setup_noreply_mail.py`, `send_*`) | Exim and Hestia on the Cloud box (SSH), SMTP2GO relay, IMAP/SMTP of a mailbox, Microsoft 365 and Google by MX | SSH as above; mailbox passwords from local env files (`noreply_mail/remote.sh` takes `NOREPLY_PW`) |
| Browser drivers and live tests (`auth_*`, `bo_*`, `cloud_*`, `studio_*`, `website_payment_screenshots.py`, `e2e_*`, `live_*_check.py`, `kitchen_probe.py`) | the live sites over HTTPS with Playwright (39 scripts) or plain HTTP | test logins `VESOPA_TEST_EMAIL`, `VESOPA_TEST_PASSWORD`; some sign in with `VESOPA_AUTH_CLIENT_ID` / `VESOPA_AUTH_CLIENT_SECRET`; pictures to `VESOPA_SHOT_DIR` |
| Firebase (`firebase_acme_challenge.py`, `firebase_auth_proxy.py`) | auth.vesopa.com over SSH, for Firebase Authentication's helper pages and Google's ACME check | SSH as above |
| AI writing and images (`gemini_image.py`, `kimi.py`, `kimi_plan.py`) | Google Gemini API; Moonshot Kimi (`KIMI_BASE_URL`, default `https://api.moonshot.ai/v1`) | `GEMINI_API_KEY`, `KIMI_API_KEY` from `.env.claude-tools` |
| Code sync (`sync-*`, `sync_*`) | none (local copies between app folders) | none |

## Structure

Scripts grouped by purpose. The docstring at the top of each one has its exact
usage.

### Deploy to the live servers (25 `deploy_*.py`)

| Script | What |
|---|---|
| `deploy_backoffice_files.py` | ship **named** `vesopa_server` files to backoffice.vesopaepos.com: backup, upload, `node --check`, restart by name, `/health`. Prefer it to a whole-folder deploy |
| `deploy_memberships.py` | the full back office deploy (`--backoffice`, `--admin`): uploads all of `src` and `public`, applies schema files, restarts; also Metric Membership |
| `deploy_admin_files.py` | admin.vesopa.com code only (backup, upload, restart, `/healthz`) |
| `deploy_auth_files.py` | named `vesopa_auth` files to auth.vesopa.com, tests on the server, roll back on failure |
| `deploy_vesopasoftware_files.py` | named `vesopasoftware/` files to vesopasoftware.com |
| `deploy_vesopaepos_site.py` | `vesopa_web/` changes since the last deployed commit to vesopaepos.com |
| `deploy_club_site.py` | a club website (LoughorRFC, PontardaweRFC): site, member host, mail forwarding, back-office venue (`club_venue.js`), Google Wallet classes, accounts. Run by Club site |
| `deploy_pontardawe_site.py` | pontardawerfc.com and member.pontardawerfc.com (`--check`, `--site-only`) |
| `deploy_pontardawe_app.py` | Pontardawe app's server side: sign-in methods, auth files, web app, Android passkey links (`--apply`, `--auth`, `--android`, `--android-check`, `--audiences`, `--no-web`) |
| `deploy_loyalty_domain.py`, `deploy_brand_and_loyalty_site.py` | loyalty.vesopa.com (2026-09-17) |
| one-off deploys | `deploy_auth_home_recaptcha.py`, `deploy_client_area_vesopa_connect.py`, `deploy_cloud_reverse_proxy.py`, `deploy_cloud_voice.py`, `deploy_data_deletion.py`, `deploy_deepseek_ai.py`, `deploy_go_demo.py`, `deploy_hosting_checkout.py`, `deploy_hosting_icons.py`, `deploy_subscriptions.py`, `deploy_tap.py`, `deploy_vesopa_dojo.py`, `deploy_vesopaepos_account_connect.py`, `deploy_websites_cookie_notice.py` (each dated in its docstring; kept as a record) |

### Server access and moves

`auth_ssh.py` (the auth.vesopa.com app), `cloud_ssh.py` (cloud.vesopa.com app;
also used by `update_venue_versions.py` and `publish_installers.py`),
`panel_ssh.py` (the hosting panel), `migrate_old_box.py` (moved the old AWS
Hestia box onto cloud.vesopa.com), `print_profile_cert.py` (printer profile
signing on the live server), `firebase_auth_proxy.py`,
`firebase_acme_challenge.py`.

### Windows apps: build, release, update venues

| Script | What |
|---|---|
| `build-installers.ps1` | build, sign and (with `-Publish`) upload Inno Setup installers for `-Apps till, kitchen, display, express, loyalty` to `dist\installers\`. Switches: `-Publish`, `-AllowUnsigned`, `-NoSign`, `-SkipFlutter`. Bundles the Visual C++ runtime |
| `publish_installers.py` | put one installer on admin.vesopa.com Downloads (refuses unsigned unless `--allow-unsigned`) |
| `update_venue_versions.py` | pin a venue to the newest installers on admin.vesopa.com, **only when the owner asks** (`--check`, `--now`, `--force`, `--only till`) |
| `release_*.py` (49) | one-off release scripts, one per release from 2026-10-08 to 2026-11-16 (for example `release_connect_1_16_6.py`, `release_store_2026_11_16.py`, `release_express_loyalty_2026_10_20.py`): back office deploy, Flutter build, Microsoft Store stage and commit, installers, in steps (`--from build|store|installers`). RELEASING.md says to copy the latest and change its version and notes. Releases since 2026-11-18 use the Windows - till release workflow instead |
| `release_startup_repair.py`, `release_store_updates.py`, `publish_memberships.py` | older release helpers |
| `fix_back_strip_keys.py` | find and fix till pages with no key back home |

### Phone apps and stores

| Script | What |
|---|---|
| `play_upload.py` | a venue app to Google Play: phone and Wear OS bundles (with native debug symbols), listing and pictures; `--track`, `--only phone|wear|listing|apps`, `--next-build`, `--halt`, `--draft`, promote, status (Google's review state of each release). Also Vesopa Go's phone and TV bundles |
| `play_check.py` | read-only: listing icon, tracks and version codes, Play's signing certificate |
| `play_signing.py` | Play's app-signing SHA-256, for `assetlinks.json` |
| `github_ios_release.py` | set `FIREBASE_IOS_API_KEY` and run "iOS - venue app" (`--run-only`, `--mode check|full|listing|publish`, `--release manual|auto`, `--status`, `--wait`, `--secret-only`). Do not add `--wait` to a dispatch: it only reads status |
| `check-store-listing.py` | checks a listing file's field lengths against store limits |
| `make_review_member.py`, `seed_review_member.py` | the store reviewers' member account and its history |
| `google_api_enable.py` | switch on a Google API in a service account's project |

Venue app makers (`make_venue_app.py`, `make_venue_art.py`, `app_store_connect.py`,
screenshots, Firebase) are in `vesopa_loyalty/tool/`.

### Venues, clubs and accounts

`club_venue.js` (a club's back-office venue, starter data, review member,
Wallet card; runs on the box), `setup_pontardawe_menu.py`,
`pontardawe_menu.py`, `pontardawe_kitchen_check.py` and
`pontardawe_cards_check.py` (read-only), `pontardawe_mail_fix.py`,
`pontardawe_test_membership.py`, `pontardawe_vp_members.py`,
`set_pontardawe_card_account.py`, `enable_pontardawe_cashback.py`,
`install_pontardawe_dojo_key.py`, `pause_pontardawe_events.py`,
`setup_metric_venue.py`, `metric_handover_pdf.py`, `grant_staff_admin.py`,
`merge_duplicate_members.py`.

### Payment provider keys

`install_online_demo_key.py` (Dojo sandbox), `install_stripe_env.py`,
`stripe_kitchen_live.py`, `stripe_vesopaepos_live.py` (live Stripe,
2026-11-08), `install_teya_env.py`, `install_barclaycard_venue.py`,
`install_wallet_certs.py` (Apple Wallet signing material onto the box).

### Mail

`route-vesopa-com-by-mx.py`, `route-vesopa-com-backup-mx.py`,
`route-vesopasoftware-com-by-mx.py`, `allow-external-mx-senders.py`,
`backoffice_mail_sender.py`, `smtp2go_relay_check.py`, `mail_login_test.py`,
`mailbox_check.py` (read-only), `setup_noreply_mail.py` with `noreply_mail/`
(`remote.sh` runs on the box, `sendtest.js`), and senders `send_dojo_invite.py`,
`send_teya_mail.py`, `send_trial_invites.py`.

### Browser drivers, screenshots and live tests

| Pattern | Count | What |
|---|---|---|
| `auth_*.py` | 13 (plus `auth_ssh.py`) | auth.vesopa.com: sign-in flow, consent, widths, overflow, no-reload, captcha, password step, two accounts |
| `bo_*.py` | 12 | back office screens: dark mode, product form, rail search, wallet log, membership UI, Express and Gym pages |
| `cloud_*.py` | 21 (with `cloud_ssh.py`) | cloud.vesopa.com: panel, webmail, Vesopa AI and voice, Bangla site and offers, SSL sweep, domain add, reverse proxy, menu cut-over |
| `studio_drive.py`, `studio_publish_drive.py` | 2 | Vesopa Studio |
| `e2e_print_drive_kitchen.py`, `e2e_terminals_kitchen.py` | 2 | end to end on live, The Vesopa Kitchen only |
| `live_membership_check.py`, `live_till_staff_check.py`, `kitchen_probe.py` | 3 | API checks against live |
| `website_payment_screenshots.py` | 1 | vesopaepos.com buying flow, for payment-provider reviews |

### Shared code sync

`sync-activity-log.sh` (`--check`), `sync-ai-client.sh` (see
[shared/README.md](../shared/README.md)), `sync_go_modes.py`,
`sync_hardware.py`, `sync_lan_link.py`, `sync_terminal_settings.py` (copy till
code into kitchen, display and Go).

### Content, art and documents

`make_hardware_photos.py`, `make_hardware_brochure.py` (product photos, spec
sheets, brochure; font in `fonts/Archivo.ttf`, OFL), `make_legal_pages.py` with
`legal_content.py`, `make_vesopa_icons.py`, `round_brand_icons.py`,
`gemini_image.py`, `kimi.py`, `kimi_plan.py`, `extract_copy.py`,
`pdf-fill/fill.mjs` (fill and flatten PDF form fields from env names).

### CI helpers

`ci_find_signing.py` (Azure Trusted Signing endpoint, account, profile),
`ci_pick_secrets.sh` (first secret of each list that is set), `ci_use_pair.sh`
(export the client id, secret and tenant that worked).

`__pycache__/` is generated.

## Running

From the repository root. On this PC Python is
`%LOCALAPPDATA%\Programs\Python\Python312\python.exe`; run with `python -I` when
a folder may hold a file named like a standard module (per notes of 2026-11-30).

```bash
python tool/deploy_backoffice_files.py src/loyalty_app.js public/app.js
python tool/deploy_pontardawe_site.py --site-only
python tool/deploy_club_site.py LoughorRFC check
python tool/play_upload.py PontardaweRFC --listing
python tool/play_check.py com.vesopaepos.pontardawerfc
python tool/github_ios_release.py --run-only --mode check --venue LoughorRFC
python tool/update_venue_versions.py --check
python tool/publish_installers.py till 1.16.63 dist/installers/VesopaEPOS-Setup-1.16.63.exe
bash tool/sync-activity-log.sh --check
```

```powershell
powershell -ExecutionPolicy Bypass -File tool\build-installers.ps1 -Apps till -NoSign
```

Every deploy script backs up what it changes, checks the result and stops at
the first problem. Run deploys only when the owner has asked.

## Status

Recent work in this folder (`git log -- tool`):

- 2026-12-04: `build-installers.ps1` gained `-NoSign` and passes `--allow-unsigned` (till 1.16.63 built on this PC).
- 2026-11-30: hardware photos, spec sheets, brochure, Merchant feed tools; payment review screenshots; Visual C++ runtime bundled by `build-installers.ps1`.
- 2026-11-27: `play_upload.py` uploads native debug symbols with every bundle; promote no longer a silent no-op; status shows Google's review state; promote mode in Android - venue app.
- 2026-11-22: Back office - patch can force-update Pontardawe's devices.
- 2026-11-19 to 2026-11-20: Play status per track and country, fresh edit retry, Android TV track, Club site workflow (Google Wallet API switched on with the Firebase admin account).

## What's left

- [ ] Windows signing and the Store API are blocked: the Entra app "Vesopa" is Microsoft-Account-only (AADSTS9002346). `build-installers.ps1` builds unsigned and `publish_installers.py` needs `--allow-unsigned` meanwhile (owner's choice, 2026-11-30). Source: docs/OWNER-REQUESTS.md, 2026-11-30. Waits on: owner (Entra).
- [ ] New Store client secret for the VesopaEPOS app, saved as `MS_STORE_CLIENT_ID` and `MS_STORE_CLIENT_SECRET`. Source: docs/OWNER-REQUESTS.md, 2026-11-20. Waits on: owner.
- [ ] Old paths: `release_store_2026_11_05.py`, `release_store_2026_11_12.py`, `release_store_2026_11_15.py`, `release_store_2026_11_16.py` and `github_ios_release.py` name `C:\Users\azureuser\...`; RELEASING.md names `C:\Users\azureuser\develop\Vesopa-Ltd`. The PC is now `C:\Users\Pontardawe\develop\Vesopa-Ltd`. Source: checked 2026-12-08. Waits on: code.
- [ ] `PontardaweRFC/build-android.ps1` (not in this folder, but used beside these tools) searches `C:\Users\azureuser\...` for the Android SDK and Flutter. Source: checked 2026-12-08. Waits on: code.
- [ ] Back office: the live `server.js` is behind git, so `deploy_backoffice_files.py` refuses it; a full back office deploy is needed before the till's Rename/Delete room and table names per room work everywhere. Source: docs/OWNER-REQUESTS.md, 2026-11-25 and 2026-11-30. Waits on: owner.
- [ ] Standing rule: run `update_venue_versions.py` (and any device update) only when the owner asks; never schedule installs. Source: notes of 2026-10-20; docs/OWNER-REQUESTS.md.
- [ ] Standing rule: no new Pontardawe RFC app build (`play_upload.py PontardaweRFC`, `github_ios_release.py`) until the owner says so. Source: docs/OWNER-REQUESTS.md, 2026-11-19.
- [ ] Standing rule: Loughor RFC watch versionCode 10015 (`LoughorRFC/venue.json`) must be raised or removed before the next watch build with `play_upload.py`. Source: docs/OWNER-REQUESTS.md, 2026-11-27.
- [ ] Standing rule: never change Exim, Hestia or the mail set-up on the live servers; mail forwarding is opt-in (`MAIL_FORWARD=1`). The mail scripts here predate this rule; ask before running one. Source: docs/OWNER-REQUESTS.md.
- [ ] `setup_pontardawe_menu.py` (DNS, domain and certificate changes) was refused to Claude sessions; the owner runs it. Per notes of 2026-10-12.
- [ ] Owner, 2026-11-30: push straight to main, no PR (per notes of 2026-11-30). This differs from the standing rule in docs/OWNER-REQUESTS.md ("pushed to main through a pull request"). Ask which applies. Waits on: owner.

## Handover notes

- `.env.claude-tools` beats the environment in `vesopa_ssh.py` on purpose:
  `VESOPA_SSH_HOST=...` in front of a command is ignored. `auth_ssh.py` and
  `cloud_ssh.py` replace only the host and app folder.
- On the Cloud box pm2 runs per Hestia user (`vesopasoftware`): go through
  `su - vesopasoftware -c 'PM2_HOME=... pm2 ...'`. As root you start a second
  daemon. Never let a deploy call `v-add-nodejs-app` (it rewrites `.env`), never
  sync `.env` upward, and restart apps by name, never `restart all`.
- From Git Bash a large `deploy_pontardawe_site.py` upload once died at about
  150 files; PowerShell worked (per notes of 2026-10-25). If every PowerShell
  hangs at start-up, Google Drive (G:) is not answering.
- Before staging an msix, unzip its `AppxManifest.xml` and check Version and
  Publisher `CN=3AD172E6-2CBA-4B09-AD50-B52C88D57FB3`; `msix:create` can crash on
  a read-only `Release\Images` folder and leave the old package (2026-10-05).
  `ms-store-submission-client/examples/preflight.js` checks this.
- The Kitchen's `msix:create` writes `build/store/vesopa-kitchen-store.msix`,
  not `runner/Release` (per notes of 2026-10-08).
- Local Android builds need `JAVA_TOOL_OPTIONS` with
  `-Djdk.net.unixdomain.tmpdir` on a plain folder, and a venue build needs
  `android/local.properties` copied from `vesopa_loyalty/android/` (per notes of
  2026-10-25).
- GitHub API from this PC: the token comes from `git credential fill` (no `gh`
  login); never echo it.
- Never print a key. Several scripts take passwords from env files or masked
  workflow inputs and say only whether they are set.
