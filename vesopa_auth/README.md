# Vesopa Auth (`auth.vesopa.com`)

Vesopa Auth is the "Continue with Vesopa" identity provider: an OAuth 2.0 /
OpenID Connect server that holds one Vesopa account per person and signs them
in to every Vesopa product. Venue staff, venue owners, club members, diners,
Vesopa's own administrators and outside developers all use it. It is a Node 22+
Express 5 app (package `vesopa_auth`, version **1.0.5** in
[package.json](package.json)). It runs on the Hestia box `34.63.118.67`
(`panel.vesopa.com`) as the pm2 app `auth.vesopa.com`, on port `20003` behind
nginx, public at <https://auth.vesopa.com>. The issuer is
`https://auth.vesopa.com` (`ISSUER`).

The original handover document is kept in full under
[Handover notes](#handover-notes) at the end of this file. Read its traps
before changing anything.

## How it fits with the other Vesopa apps

Every product is an OAuth client (a row in `applications`, added by a
numbered file in [schema/](schema/)). Auth never writes to a product's
database; each product links its own users to the Vesopa account by the
token's subject and verified email.

| Client slug | Product and where it signs in | How |
|---|---|---|
| `vesopa-backoffice` | Back office (`backoffice.vesopaepos.com`, `vesopa_server`) | confidential client, code flow; also calls `/api/app/*` |
| `vesopa-epos`, `vesopa-kitchen`, `vesopa-display`, `vesopa-express` | Till, kitchen screen, customer display, kiosk (Flutter apps) | public client, PKCE, loopback or device hand-off; the app sends the ID token to the back office to be commissioned |
| `vesopa-go` | Vesopa Go phone/tablet app; also `go.vesopa.com/signup` (schema_029, 2026-11-17) and `passport.vesopa.com/flow` (schema_030, 2026-11-26) | public client, PKCE; the back office exchanges the web codes (`go_onboarding.js`) |
| `vesopa-menu` | QR menu, `menu.vesopa.com` (old `menu.vesopaepos.com` kept) | guest stays the default |
| `vesopa-loyalty` | Vesopa Loyalty app, `loyalty.vesopa.com` and its `/admin` editor; venue/club apps (Pontardawe RFC, The Vesopa Kitchen; Loughor RFC per notes) | native client; Apple, Google and passkey sheets through `/oauth/native` |
| `vesopa-gift`, `vesopa-gift-shop` | Vesopa Gift console and shop, `gift.vesopa.com` (old `gift.vesopaepos.com` kept) | code flow |
| `vesopa-cloud` | Hosting panel `cloud.vesopa.com` (self-enrol since schema_020) | code flow |
| `vesopa-metric` | Metric Membership, `metric.vesopa.com` | code flow |
| `vesopasoftware-portal` | Client area, `vesopasoftware.com/portal` | code flow |
| `vesopaepos-account` | Customer account, `vesopaepos.com/account` | code flow |
| `vesopa-admin-console` | `admin.vesopa.com`, Vesopa's own admin (Continue with Vesopa is its only door) | code flow |
| `vesopa-epos-admin` | EPOS admin console; venues become organisations (schema_024) | code flow |

Other links:

* Apps built on Firebase Authentication (the club apps) send their email
  links to `https://auth.vesopa.com/__/auth/action`, answered by
  [src/routes/firebase_action.js](src/routes/firebase_action.js).
* Apps that hold personal data register a **privacy provider** (HTTPS endpoint
  plus shared secret, table `application_privacy_providers`). Auth calls it to
  look up and erase data when somebody deletes their account, and the app's
  server calls back to `/privacy/v1/member-passkeys`.
* Club passkeys for Pontardawe RFC live on `pontardawerfc.com`, served by the
  back office, not by this app (per notes of 2026-10-25). Vesopa passkeys here
  use `WEBAUTHN_RP_ID` (the apex domain).
* Database: MariaDB 11.8 database `vesopasoftware_authdb`, user
  `vesopasoftware_authuser`, on the same box. Only this app uses it.
* The same box also runs `cloud.vesopa.com` and `vesopasoftware.com`. See the
  warnings in the handover notes.

## APIs and connections

Base URL `https://auth.vesopa.com` (nginx, TLS) to `127.0.0.1:20003`
(`PORT`, also set in [ecosystem.config.cjs](ecosystem.config.cjs)). All routers
are mounted at `/` in [src/server.js](src/server.js); paths below are from the
route files.

### Routes served

| Area | Caller | Main paths | File |
|---|---|---|---|
| Health and site files | monitors, crawlers | `GET /health`, `/robots.txt`, `/.well-known/security.txt` | [src/server.js](src/server.js) |
| OIDC discovery and keys | every client | `GET /.well-known/openid-configuration`, `GET /jwks.json` | [src/routes/oidc.js](src/routes/oidc.js) |
| OIDC / OAuth | every client | `GET /authorize` and `/oauth/authorize`, `POST /oauth/consent`, `POST /oauth/token` (authorization_code, refresh_token, client_credentials), `GET /oauth/userinfo`, `POST /oauth/revoke`, `POST /oauth/introspect`, `GET /oauth/logout` | [src/routes/oidc.js](src/routes/oidc.js) |
| Native sign-in | venue apps, Go (Apple/Google/passkey sheets) | `POST /oauth/native` (JSON, returns a code for `/oauth/token`) | [src/routes/native.js](src/routes/native.js) |
| Desktop hand-off | till, kitchen, desktop apps | `GET /device/callback` | [src/routes/device.js](src/routes/device.js) |
| Sign-in pages | people in a browser | `GET /`, `GET /login`, `POST /login`, `/login/verify`, `/login/password`, `/login/use-code`, `/login/resend`, `/login/set-password`, `POST /logout`, `GET /docs`, `GET /invite/:token` | [src/routes/auth.js](src/routes/auth.js), [src/routes/pages.js](src/routes/pages.js) |
| Second factor and step-up | people | `/login/second` (+ `/sms`, `/email`), `/step-up` (+ `/sms`, `/email`), `POST /second/passkey` | [src/routes/stepup.js](src/routes/stepup.js) |
| Social sign-in | people | `GET /auth/:provider`, `GET`/`POST /auth/:provider/callback` (google, apple, microsoft, github) | [src/routes/social.js](src/routes/social.js) |
| Passkeys / WebAuthn and TOTP | people | `POST /webauthn/register/options`, `/webauthn/register/verify`, `/webauthn/authenticate/options`, `/webauthn/authenticate/verify`; `POST /account/totp/start`, `/confirm`, `/disable`, `/account/recovery-codes`, `/account/passkeys/:id/remove` | [src/routes/mfa.js](src/routes/mfa.js) |
| Account area | signed-in people | `/account`, `/account/subscriptions`, `/account/wallet`, `/account/profile` (+ `/edit/:field`), `/account/avatar`, `/account/security`, `/account/password`, `/account/linked` (+ add, confirm, remove), `/account/recovery/:id`, `/account/devices`, `/account/signout-everywhere`, `/account/history`, `/account/apps` (+ revoke) | [src/routes/account.js](src/routes/account.js) |
| Several accounts, re-auth | signed-in people | `/account/choose`, `/account/switch`, `/account/forget`, `/account/signout`; `/account/confirm` (+ `/code`) | [src/routes/choose.js](src/routes/choose.js), [src/routes/reauth.js](src/routes/reauth.js) |
| Delete account | anyone (code by email), store listings | `GET /delete-account`, `POST /delete-account/start`, `/delete-account/code`, `/delete-account/choose`, `GET /delete-account/:venue` (e.g. `loughor-rfc`), `POST /delete-account/confirm`, `/delete-account/requests/:publicId` (+ `/cancel`), `GET /account/delete` | [src/routes/deletion.js](src/routes/deletion.js), [src/deletion.js](src/deletion.js) |
| Firebase email actions | club apps' emails | `GET`/`POST /__/auth/action` and `/actions` | [src/routes/firebase_action.js](src/routes/firebase_action.js) |
| Policies | everybody, store reviewers | `/policies`, `/privacy`, `/cookies`, `/terms`, `/acceptable-use`, `/data-processing`, `/retention`, `/security`, `/your-data-rights`, aliases `/gdpr`, `/dpa` | [src/routes/policies.js](src/routes/policies.js), [content/policies/](content/policies/) |
| Developer portal | developers | `/developers`, `/developers/new`, `/developers/a/:clientId` with `/settings`, `/redirects`, `/credentials`, `/secrets`, `/grants`, `/scopes`, `/roles`, `/people` (+ `/invite`), `/team`, `/signin`, `/logo/remove`, `/archive`, `/webhooks` (+ update, rotate, test, remove) | [src/routes/developers.js](src/routes/developers.js) |
| Admin console | Vesopa staff | `/admin`, `/admin/people` (+ `/:publicId`, `/recover`), `/admin/applications`, `/admin/activity`, `/admin/health`, `/admin/settings`, `/admin/invitations` (+ revoke, resend), `/admin/recoveries`, `/admin/deletions` (+ `/settings`, `/:publicId`, `/:publicId/:action`) | [src/routes/admin.js](src/routes/admin.js) |
| App API (server to server) | confidential clients, e.g. the back office, with client credentials | `POST /api/app/invitations`, `/api/app/invitations/list`, `/api/app/invitations/:id/revoke`, `/api/app/entitlements` | [src/routes/appapi.js](src/routes/appapi.js) |
| Privacy API (server to server) | an app's server, signed with its privacy-provider secret (`vesopa-signature`, `vesopa-application` headers, `application/vesopa+json`) | `POST /privacy/v1/member-passkeys`, `/privacy/v1/member-passkeys/remove` | [src/routes/member_passkeys.js](src/routes/member_passkeys.js) |

nginx on the box also proxies Firebase's helper pages (`/__/auth/handler`,
`/__/auth/iframe`, `/__/firebase/init.json`) to `vesopa.firebaseapp.com`; that
is set by [../tool/firebase_auth_proxy.py](../tool/firebase_auth_proxy.py), not
by this app. Whether it is in place now is not checked here.

### Outbound connections

Names only; values are in the server's `.env` (template:
[.env.example](.env.example)) and, for tools, `.env.claude-tools` at the repo
root.

| Service | Host | Direction, purpose | Auth (names only) | Code |
|---|---|---|---|---|
| MariaDB | `localhost` / `DB_HOST`, database `vesopasoftware_authdb` | out; all data, rate limits, sessions | `DB_USER`, `DB_PASSWORD` (`DB_NAME`, `DB_PORT`, `DB_POOL`) | [src/db.js](src/db.js), [src/config.js](src/config.js) |
| Mail (exim on the box) | `SMTP_HOST` = `panel.vesopa.com:25`, STARTTLS | out; sign-in codes, invitations, deletion mail, From `MAIL_FROM` | none (local server); `SMTP_USER`/`SMTP_PASSWORD` optional. exim relays vesopa.com mail on via SMTP2GO per notes of 2026-11-08 (outside this app) | [src/mailer.js](src/mailer.js) |
| Google sign-in | `accounts.google.com`, `oauth2.googleapis.com`, `www.googleapis.com/oauth2/v3/certs` | out; web sign-in and native ID token checks | `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `NATIVE_GOOGLE_AUDIENCES` | [src/providers.js](src/providers.js), [src/routes/native.js](src/routes/native.js) |
| Sign in with Apple | `appleid.apple.com` (authorize, token, keys) | out; client secret JWT minted from the .p8 key | `APPLE_TEAM_ID`, `APPLE_SERVICE_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY_PATH` (file), `NATIVE_APPLE_AUDIENCES` | [src/providers.js](src/providers.js), [src/routes/native.js](src/routes/native.js) |
| Microsoft / Entra ID | `login.microsoftonline.com`, `graph.microsoft.com` (profile photo) | out; app registration "Vesopa" (`335a71ee…`) | `MICROSOFT_CLIENT_ID`, `MICROSOFT_CLIENT_SECRET`, `MICROSOFT_TENANT`, `MICROSOFT_TOKEN_MODE`, `MICROSOFT_PUBLIC_CLIENT` | [src/providers.js](src/providers.js), [src/avatars.js](src/avatars.js), [scripts/probe-microsoft.js](scripts/probe-microsoft.js) |
| GitHub | `github.com/login/oauth`, `api.github.com` | out; sign-in | `GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET` | [src/providers.js](src/providers.js) |
| Google reCAPTCHA v3 | `www.google.com/recaptcha/api/siteverify` (page loads `www.google.com/recaptcha`, `www.gstatic.com/recaptcha`) | out; score, fails open after 4 s | `RECAPTCHA_SITE_KEY`, `RECAPTCHA_SECRET_KEY`, `RECAPTCHA_THRESHOLD` (or `VESOPA_AUTH_CAPTCHA_*`) | [src/captcha.js](src/captcha.js), [public/js/captcha.js](public/js/captcha.js) |
| Firebase / Google Identity Toolkit | `identitytoolkit.googleapis.com/v1` | out; applies Firebase email action codes | the link's `apiKey`, allowed by `FIREBASE_WEB_API_KEYS` | [src/routes/firebase_action.js](src/routes/firebase_action.js) |
| Postcoder SMS | `ws.postcoder.com/pcw` | out; UK (+44) phone codes, Postcoder makes and checks the code | `POSTCODER_API_KEY`, `SMS_PROVIDER`, `SMS_COUNTRIES` | [src/sms.js](src/sms.js) |
| BulkSMSBD | `BULKSMSBD_URL` (default in code) | out; Bangladesh (+880) codes | `BULKSMSBD_API_KEY`, `BULKSMSBD_SENDER_ID` | [src/sms.js](src/sms.js) |
| IP country lookup | `ipwho.is` (`GEO_ENDPOINT`) | out; country for devices and history | `GEO_SALT`, `GEO_ENABLED`, `GEO_TIMEOUT_MS` | [src/geo.js](src/geo.js) |
| Privacy providers (other Vesopa servers, e.g. back office, club servers) | each app's registered `endpoint_url` | out; `lookup` and `erase` on account deletion; in: member passkeys | per-app shared secret, stored encrypted in `application_privacy_providers` (HMAC `vesopa-signature`) | [src/deletion.js](src/deletion.js), [scripts/set-privacy-provider.js](scripts/set-privacy-provider.js) |
| Developer webhooks | each app's registered URL | out; account events | per-webhook signing secret in the database | [src/webhooks.js](src/webhooks.js) |
| Avatars | Google/GitHub picture URLs from the ID token, Microsoft Graph | out; copy the profile picture once | the provider's access token | [src/avatars.js](src/avatars.js) |

Other secrets the app reads (names only): `CODE_PEPPER`, `PASSWORD_PEPPER`,
`ENCRYPTION_KEY`, `SUBJECT_PEPPER`, `ADMIN_EMAIL`, `ADMIN_PASSWORD`,
`COOKIE_DOMAIN`, `WEBAUTHN_RP_ID`, `WEBAUTHN_RP_NAME`, `WEBAUTHN_ORIGINS`,
`NATIVE_PASSKEY_ORIGINS`, `ACTIVITY_LOG_DIR`, plus session and retention
timers in [src/config.js](src/config.js). Signing keys are in the database,
encrypted with `ENCRYPTION_KEY`, rotated by `npm run keys:rotate`.

## Structure

```
vesopa_auth/
  README.md                         this file
  OAuthTasksWithProperStructureInfo.md  plan of record: architecture, decisions, phases (some ticks stale, see Status)
  PLAN-REDESIGN.md                  redesign plan, closed (all items done per PLAN-1691.md)
  PLAN-1691.md                      round two: faults found on phone, iPad and till; "Still open" at the end
  Vesopa Oauth Configuration.md     provider registration notes (Apple, Google, Microsoft, GitHub); see What's left
  _VesopaEPOS(Microsoft Graph format).json  export of the "VesopaEPOS" Entra registration (Store client, not the sign-in one)
  CompactDesignLiked.png            the compact sign-in layout the owner liked
  headerLogoAlignmentIssue.png      screenshot of an old header logo fault
  .env.example                      every environment name, with notes; the real .env is only on the server
  .pw.tmp                           empty file, tracked in git (leftover)
  ecosystem.config.cjs              pm2 config: name auth.vesopa.com, fork mode, port 20003, logs/
  package.json, package-lock.json   npm, version 1.0.5, Node >=22
  content/policies/                 the policy documents (Markdown) served at /privacy, /terms, ...
  design_mistakes/                  phone screenshots of design faults the owner reported
  plan/                             Kimi K3's four specifications (identity, protocol, MFA, product) and their prompts
  reference_design/                 VesopaOauthReference.md plus the reference screenshots the account area is built to
  schema/                           schema.sql, numbered migrations 002 to 030 (most add clients), verify-uniqueness.sql
  scripts/                          deploy.py, provision and seed, admin one-offs (merge-users, heal-provider-emails, set-password, ...), smoke tests; lib/consent.js
  src/                              the application
    server.js                       Express app, middleware, router mounts, /health
    config.js, db.js                environment (fail-fast) and MySQL pool
    oauth/                          clients.js (client lookup, redirect rules), tokens.js (codes, access, refresh, ID tokens)
    routes/                         one file per area (table above)
    *.js                            identity, sessions, crypto, keys, factors, captcha, mailer, sms, geo, deletion, webhooks, invitations, venues, settings, rollups, ...
  test/                             node --test: crypto, normalise, views, native, accounts, invite-route, venues
  views/                            EJS templates; account/, admin/, developers/, partials/ subfolders
  public/                           css/, js/, fonts/, brand/ (logos, icons, BRAND.md), favicon, shared cookie notice
  node_modules/                     generated by npm install, not in git
  logs/                             on the server only (pm2 and activity logs)
```

## Build, run, test, deploy

Local:

```bash
cd vesopa_auth
npm install
cp .env.example .env      # fill in; production refuses to start without the four secrets
npm run dev               # node --watch src/server.js
npm start                 # node src/server.js
npm test                  # node --test; test/connections.test.js says how to give it a database
npm run seed              # scripts/seed.js
npm run keys:rotate       # scripts/rotate-signing-key.js
```

`scripts/rotate-signing-key.js` is named in package.json but is not in
[scripts/](scripts/) (checked 2026-12-08).

On the server it runs under pm2 with [ecosystem.config.cjs](ecosystem.config.cjs),
always as the `vesopasoftware` user and always by name:
`su - vesopasoftware -c 'PM2_HOME=/home/vesopasoftware/.pm2 pm2 restart auth.vesopa.com'`.

Deploy tools (run from the repo root on the owner's PC; they use SSH settings
from `.env.claude-tools`):

| Tool | What it does |
|---|---|
| [scripts/deploy.py](scripts/deploy.py) | full deploy: upload, npm install, schema, template check, restart, verify (`--no-schema`, `--restart-only`) |
| [scripts/app-logos.js](scripts/app-logos.js) | each of Vesopa's own applications gets the logo in `scripts/app-logos/<slug>.png` where it has none (Back office - patch, target auth, run `auth-app-logos`) |
| [../tool/deploy_auth_files.py](../tool/deploy_auth_files.py) | ship named files only: backup, upload, `npm test` on the server, restart `auth.vesopa.com`, check `/health` |
| [../tool/deploy_auth_home_recaptcha.py](../tool/deploy_auth_home_recaptcha.py) | one-off of 2026-10-03: homepage and reCAPTCHA-loads-once (`--apply`) |
| [../tool/deploy_pontardawe_app.py](../tool/deploy_pontardawe_app.py) `--auth --apply` | uploads the auth files listed in the tool, tests, rolls back on failure, restarts ([../RELEASING.md](../RELEASING.md) section 6) |
| [../tool/deploy_data_deletion.py](../tool/deploy_data_deletion.py) | put account and data deletion live (2026-09-17) |
| [../tool/firebase_auth_proxy.py](../tool/firebase_auth_proxy.py) | nginx proxy for Firebase helper pages (`--remove` to undo) |
| [../tool/auth_ssh.py](../tool/auth_ssh.py) | run, put, get and pm2 on the auth box (`@app` for the app path) |
| `tool/auth_*.py` | screenshot and browser checks: `auth_shot`, `auth_measure`, `auth_nav_test`, `auth_loadbar_test`, `auth_width_test`, `auth_noreload_test`, `auth_overflow`, `auth_password_step_test`, `auth_captcha_test`, `auth_accounts_test`, `auth_consent_shot`, `auth_console_shot`, `auth_flow_shot` |
| others that touch auth clients | `deploy_client_area_vesopa_connect.py`, `deploy_vesopaepos_account_connect.py`, `deploy_memberships.py`, `grant_staff_admin.py`, `setup_metric_venue.py` |

GitHub Actions: no workflow deploys this app. `.github/workflows/backoffice-patch.yml`
targets the same box (`root@34.63.118.67`) for the back office only, and
`.github/workflows/go-recon.yml` (read only) lists Vesopa Auth client ids.
Tests that matter run on the server against the live domain; see
[Testing](#3-testing) in the handover notes.

## Status

Done and live (dates from git and the owner's notes):

* 2026-09-09: one address one account, consent screen, account hub, developer
  portal, admin console.
* 2026-09-17: account and data deletion (`/delete-account`, `/admin/deletions`);
  menu and gift moved to `menu.vesopa.com` / `gift.vesopa.com` (schema_023).
* 2026-09-27: Metric Membership client; activity log.
* 2026-10-03: homepage refresh, reCAPTCHA loads once, vesopasoftware.com client area.
* 2026-10-05: `admin.vesopa.com` client; Metric Group venue grants.
* 2026-10-11 to 2026-10-13: native sign-in (`/oauth/native`) for venue apps; Firebase
  email action page (version 1.0.5, 2026-10-12); member passkeys API; invitation
  page fixed.
* 2026-10-15: second step only when an authenticator is on.
* 2026-10-24: `vesopaepos.com/account` client.
* 2026-10-27/28: Vesopa Go client; Apple sheet sign-in in Go.
* 2026-11-02: passkey works from the password step.
* 2026-11-07: a provider's confirmed email becomes the account's confirmed
  email row (commit 0bcebedf, deployed per notes). Accounts 128 (GitHub) and
  152 (Google) were merged into 83 with `merge-users.js`, per notes of 2026-11-07.
* 2026-11-17: `go.vesopa.com/signup` return address (schema_029).
* 2026-11-26/27: `passport.vesopa.com/flow` return address (schema_030), in the
  Go 1.2.74 commit; applied by "Go - server live" per OWNER-REQUESTS, not
  checked on the live database here.

Known drift:

* `npm test` runs 5 test files; `test/` has 7 (`invite-route.test.js` and
  `venues.test.js` are left out).
* `npm run keys:rotate` points at a script that is not in the repo.
* Version stays 1.0.5 although auth code changed after 2026-10-12.
* [OAuthTasksWithProperStructureInfo.md](OAuthTasksWithProperStructureInfo.md)
  still shows these unticked, but the code has them: SMS second factor
  (`/login/second/sms`), `acr_values` step-up (`src/factors.js`), webhooks,
  invitations, the menu as a client.
* The handover's tree lists schema to 003; there are now migrations to 030,
  with two `017_` and two `028_` files.
* Handover item 3 says the Microsoft callback must be under Web; per notes of
  2026-11-04 the Azure registration still had it under Single-page application
  (AADSTS90023 on 2026-10-13).
* Whether the server's code matches git `main` is not checked here.

## What's left

- [ ] **Rotate the shared password** (database user `vesopasoftware_authuser`, `info@vesopasoftware.com`, mail accounts); it is in public git history. Source: handover section 7.1, PLAN-1691.md, plan section 10. Waits on: owner.
- [ ] **Microsoft callback under Web, not Single-page application** in Entra ID > App registrations > Vesopa > Authentication. Source: notes of 2026-11-04, PLAN-1691.md. Waits on: owner (Microsoft portal). Check with `node scripts/probe-microsoft.js`.
- [ ] **Microsoft verified-publisher status** (Partner Center). Source: handover 7.6, plan section 10. Waits on: owner / Microsoft.
- [ ] **ICO registration number** into `content/policies/privacy-policy.md` and `your-data-rights.md`. Source: handover 7.6, plan section 10. Waits on: owner.
- [ ] **Go 1.2.74 "More > Delete my Vesopa account"** opens `auth.vesopa.com/delete-account` (`vesopa_go/lib/ui/pages/more.dart`). Built 2026-11-26, **not live**; the auth route itself is live since 2026-09-17. Source: docs/OWNER-REQUESTS.md (2026-11-26). Waits on: owner (back office patch first, then the 1.2.74 store builds).
- [ ] **Loughor RFC deletion link** `https://auth.vesopa.com/delete-account/loughor-rfc` into Play Console. Source: docs/OWNER-REQUESTS.md (2026-11-19 section), "in progress". Waits on: owner. Also check that a `loughor-rfc` privacy provider exists, since `/delete-account/:venue` looks the slug up there (code).
- [ ] **Confirm schema_030 (Passport return address on the `vesopa-go` client) is on the live database.** Source: docs/OWNER-REQUESTS.md 2026-11-26. Waits on: code check.
- [ ] **Native audiences for new venue apps**: the code default for `NATIVE_APPLE_AUDIENCES` lists only `com.vesopaepos.pontardawerfc` and `com.vesopaepos.thevesopakitchen`; check the live `.env` has Loughor and Go if they use `/oauth/native`. Source: src/routes/native.js, 2026-12-08. Waits on: code check.
- [ ] **reCAPTCHA keys in the live `.env`**: handover 7.2 says not set; the 2026-10-03 deploy shipped the reCAPTCHA page code. Not confirmed. Waits on: code check.
- [ ] **heal-provider-emails.js --apply** for the 3 accounts to adopt in the 2026-11-07 report; `--apply` was refused once and it is not recorded as run. Source: notes of 2026-11-07. Waits on: owner.
- [ ] Review `Vesopa Oauth Configuration.md` and decide whether it belongs in git. Source: 2026-12-08. Waits on: owner.
- [ ] **Card authorisation**: deliberately not built; belongs at the gateway. Source: handover 7.4. Waits on: owner decision.
- [ ] **Hosting panel migration**: `smoke-panel-sso.js` passes and it has its own flag; whether the flag is on is not recorded. Source: handover 7.5 (2026-09). Waits on: owner.
- [ ] **Retire old callbacks** on `menu.vesopaepos.com` and `gift.vesopaepos.com` once the old hosts are retired. Source: schema_023 (2026-09-17). Waits on: owner, then code.
- [ ] **Live-domain proofs not recorded as done**: SSL Labs A+, mail score 9+/10, a backup restored to a scratch database, an off-box uptime probe. Source: plan sections 9 and 10 (undated). Waits on: code / owner.
- [ ] **Tidy drift**: add the two missing test files to `npm test`, add or remove `keys:rotate`, tick the built items in the plan, delete `.pw.tmp`. Source: this README, 2026-12-08. Waits on: code.

## Handover notes

The original README, kept word for word; headings are one level lower.

### Vesopa OAuth — `auth.vesopa.com`

The identity provider that is replacing every login across Vesopa Ltd: the EPOS
till, the QR dine-in menu, the back office, the hosting control panel, and
whatever is built next.

**It is live and working.** 465 automated checks pass against the real domain —
not a local mock — and a person can create an account, sign in and manage it
today. A developer can create an OAuth application, register a redirect URI and
mint a credential without touching this repository or the database.

> This file is the **handover**: what exists, how to work on it, and the traps
> that have already cost time. [`OAuthTasksWithProperStructureInfo.md`](OAuthTasksWithProperStructureInfo.md)
> is the **plan**: the architecture, the decisions and their reasoning, and the
> phases still to come. Read this one to do work; read that one to understand
> why the work is shaped as it is.

---

### 1. Where everything is

| | |
|---|---|
| Live site | <https://auth.vesopa.com> |
| Server | `root@34.63.118.67` — the Hestia box, hostname `panel.vesopa.com` |
| App directory | `/home/vesopasoftware/web/auth.vesopa.com/private/nodeapp` |
| Port | `20003` behind nginx (20001 and 20002 belong to other apps) |
| Database | `vesopasoftware_authdb`, user `vesopasoftware_authuser` |
| Process | pm2, named `auth.vesopa.com`, running as the `vesopasoftware` user |
| Stack | Node 24, Express 5, EJS, mysql2, MariaDB 11.8 |

**This box also runs `cloud.vesopa.com` and `vesopasoftware.com`.** They are live
products. Never `pm2 restart all`, never `v-rebuild-web-domains` across the
account, and never change a system package or a shared template without asking
the owner first.

```
vesopa_auth/
  README.md                              this file
  OAuthTasksWithProperStructureInfo.md   the plan, the decisions, what is left
  plan/            Kimi K3's four specifications, unedited, plus the prompts
  schema/          schema.sql, schema_002_runtime.sql, schema_003_*.sql, verify-uniqueness.sql
  scripts/         deploy, provision, seed, and the smoke tests
  src/             the application
  test/            node --test
  views/           EJS templates
  public/          css, js, brand assets
  content/policies/  the eight policy documents, as Markdown
  .env             the live environment, pulled from the server (gitignored)
```

---

### 2. Working on it from this Windows machine

`rsync`, `sshpass` and an interactive `ssh` password do not work here, so
everything goes through a paramiko helper.

```bash
# Deploy: upload, install, apply schema, check templates, restart, verify.
python vesopa_auth/scripts/deploy.py
python vesopa_auth/scripts/deploy.py --no-schema     # skip the schema step
python vesopa_auth/scripts/deploy.py --restart-only

# Anything on the server.
python tool/auth_ssh.py run "pm2 status"
python tool/auth_ssh.py put vesopa_auth/src "@app/src"
python tool/auth_ssh.py get "@app/.env" vesopa_auth/.env
python tool/auth_ssh.py pm2 "restart auth.vesopa.com"

# Look at it.
python tool/auth_shot.py <tag> <path> [widths]   # screenshots, light and dark
python tool/auth_measure.py login ".btn"         # measure real elements
python tool/auth_nav_test.py                     # the no-reload router
```

**Use `@app` for remote paths, never a literal `/home/...`.** Git Bash rewrites
POSIX-looking arguments on their way to a native Windows program, so a literal
path arrives as `C:/Program Files/Git/home/...` and every call fails with "No
such file". The same applies to `tool/auth_shot.py login /login` — pass `login`
without the leading slash.

**`tool/auth_ssh.py` is not the same as `.claude/skills/vesopa-ops/scripts/vesopa_ssh.py`.**
That one points at a *different server* (the EPOS back office) and will happily
run your command there. Setting `VESOPA_SSH_HOST=` in front of it does nothing —
it reads `.env.claude-tools` and the file deliberately beats the environment.

---

### 3. Testing

Everything runs **on the server, against the live domain**, because that is where
nginx, the certificate, the cookie flags and the real database are.

```bash
python tool/auth_ssh.py run "cd @app && node --test test/*.test.js"        # 138
python tool/auth_ssh.py run "cd @app && bash scripts/smoke-login.sh"       #  28
python tool/auth_ssh.py run "cd @app && node scripts/smoke-oidc.js"        #  41
python tool/auth_ssh.py run "cd @app && node scripts/smoke-social.js"      #  40
python tool/auth_ssh.py run "cd @app && node scripts/smoke-portal.js"      #  55
python tool/auth_ssh.py run "cd @app && node scripts/smoke-password.js"    #  21
python tool/auth_ssh.py run "cd @app && node scripts/smoke-mfa.js"         #  29
python tool/auth_ssh.py run "cd @app && node scripts/smoke-webhooks.js"    #  32
python tool/auth_ssh.py run "cd @app && node scripts/smoke-phase5.js"      #  33
python tool/auth_ssh.py run "cd @app && node scripts/smoke-device-flow.js" #  23
python tool/auth_ssh.py run "cd @app && node scripts/smoke-till-sso.js"    #  34
python tool/auth_ssh.py run "cd @app && node scripts/smoke-backoffice-sso.js" # 18
python tool/auth_ssh.py run "cd @app && node scripts/smoke-panel-sso.js"   #  17

python tool/auth_nav_test.py                                              #  15
python tool/auth_loadbar_test.py                                          #  11
python tool/auth_width_test.py 360                                        #  21
```

What each one is for, where it is not obvious:

* **`smoke-password.js`** — the identifier goes in and a PASSWORD page comes
  back, not an emailed code; the password signs the person in; the way out from
  under it still sends a code; and an application whose policy says otherwise
  gets otherwise. A wrong password must not reveal whether the account exists.
* **`smoke-portal.js`** — creates an application through the web interface,
  registers redirect URIs, mints a secret and **uses it against `/oauth/token`**.
  Its refusals are the product: `http://`, wildcards, `#fragment`, `localhost`,
  removing the last redirect URI, a browser app asking for a secret, an SVG
  logo, and switching every sign-in method off.
* **`smoke-device-flow.js`** — the desktop round trip: browser out, consent,
  the hand-off page, the app exchanging the code with PKCE and NO secret, and
  then revoking the link and proving the app can reconnect. A code presented
  with the WRONG verifier is refused, which is what makes a custom scheme safe.
* **`tool/auth_width_test.py`** — no page is wider than the phone it is on. A
  grid item's default `min-width: auto` is why this keeps happening, and it is
  invisible on a laptop, so it ships.
* **`tool/auth_loadbar_test.py`** — the progress bar appears on a routed link,
  on a form submit, and on the hand-off to a provider. The last is the longest
  wait on the site and the one the router never sees.
* **`scripts/lib/consent.js`** — not a test; the shared "answer the consent
  screen" step. Four suites drive `/oauth/authorize`, consent now applies to
  first-party applications too, and without this each of them rediscovers the
  same two details separately. It has the details written down.

### 4. What is done

#### Working, proven on the live domain

**The sign-in itself**

* **Identifier first, then a password, with a way out.** One field; the server
  finds the person and then shows the password step — small mark top-left,
  "Hi &lt;name&gt;", an account chip saying WHICH account is about to be signed
  in, one field, and **"Email me a code instead"** underneath. The phrasing
  avoids "OTP" deliberately: it is jargon a diner has never met.
* **What an application asks for first is a setting.** `password_first`,
  `code_first` or `provider_only`, defaulting from `/admin/settings` and
  overridable per application. It decides what LEADS, never what is possible —
  and is ignored for somebody with no password, because an empty password box
  is a question with no answer.
* **Which ways in an application offers is a table of rows**
  (`application_auth_methods`), not a column each: password, email code, text
  code, passkey, Google, Microsoft, Apple, GitHub — and whatever comes next,
  which is one entry in `src/authmethods.js` and no migration.
* **reCAPTCHA v3, which never locks anybody out.** A low score does not refuse;
  it drops the password fast path and asks for an emailed code. A **missing**
  token is treated as no evidence at all and changes nothing — it used to
  degrade, and the day the keys were configured that quietly took the password
  step away from everybody whose browser blocks google.com. Only a token Google
  rejects, or one minted for a different action, is refused; if Google does not
  answer in four seconds it fails **open**.
* **One address, one account.** An address a provider has verified is matched
  against an address typed on the sign-in page, in both directions — so signing
  in with GitHub and later typing the same address reaches the same account
  rather than making a second one. Both sides are proofs of the same fact: the
  provider verified the mailbox and so did we.
* **Email codes and phone codes**, social sign-in with **Google, Apple,
  Microsoft and GitHub**, **passkeys**, **TOTP** with recovery codes, and
  step-up authentication.

**The account area** — rebuilt to `reference_design/VesopaOauthReference.md`

* **A hub at `/account`**: an identity card whose avatar carries a badge and IS
  the control, then rows in colour-grouped clusters. No tab strip on a phone —
  that strip was slicing "How you s…" in half at 360px.
* **Subscriptions and a wallet**, on the reference's model: grouped by state,
  product tile, product name as a link, plan, status line. **Cards are recorded
  and never charged** — there is no card number in the schema and no code path
  to money.
* **Nothing is wider than the viewport.** The profile picture control was the
  cause (min-content 357px on a 360px screen) and is now the avatar itself.
* **Devices and sign-in history say WHERE**, not just which four numbers — the
  country is looked up server-side (`src/geo.js`, ported from
  `vesopa_hosting`), cached three deep, and each row carries a mark for the
  KIND of machine. `scripts/backfill-countries.js` fills in rows written before
  the lookup existed.
* **"Getting back in" is its own panel**, with an Email/Phone toggle like the
  sign-in page. Changing a recovery address asks for the password, the
  authenticator, or a code to the ORDINARY address first — never to the
  recovery one, which would be a circle with nobody outside it. See
  `src/reauth.js`.
* **The picture upload works.** It did not: the template said the form
  "submits itself when a file is chosen" and the script that would have done
  that was never written, so choosing a picture did nothing at all.

**Consent, and who is allowed in**

* **The consent screen fits one phone screen.** Who is about to be signed in,
  what is asking, the permission list COLLAPSED behind a tap, then Allow and
  Not now. The account chip at the top is a control — pressing it signs out and
  comes back to the same authorisation as somebody else.
* **An administrator of the application is warned.** Consent granted by the
  person who administers the app is not a customer's consent; the screen says
  so and makes switching the primary action.
* **Anybody may hold a Vesopa account; no application has to take everybody.**
  `applications.allow_self_enroll` decides, per application: the QR menu enrols
  whoever scans a table, the back office and the till do not.
* **Being turned away is a page, not a bounce.** It used to redirect to the
  application with `error=access_denied`, which arrived as "we could not finish
  signing you in" — indistinguishable from a fault. It now says, on this
  domain, that the account is fine and simply is not on the list, shows the
  address to quote, and offers to switch account.
* **Invitations, from two places.** `/developers/a/<id>/people` for somebody
  who builds on Vesopa, and `POST /api/app/invitations` (client credentials,
  confidential clients only) for an application inviting on a manager's behalf
  — which is what the back office's "Invite through Vesopa" uses.

**For developers** — `/developers`

* Create an application, register redirect URIs, mint and revoke secrets,
  choose scopes and roles, upload a logo, see who uses it and who may edit it.
* **How people sign in** — per-application methods, policy, and consent.
* **Access is grantable per application**, not only per organisation.
* **The desktop hand-off** — a page on this domain that says it worked and
  offers to open the app, for the flow people know from VS Code and Google.

**For administrators** — `/admin`

Overview, people search, applications, activity, health, sign-in settings. The
figures come from daily rollups, never a `GROUP BY` over raw events. There is
no way to sign in as somebody, deliberately, and opening an account is audited
where that person can see it.

**In the products**

* **Back office** — Vesopa Auth and nothing else, behind
  `VESOPA_AUTH_BACKOFFICE_ONLY`. Driven end to end in a browser: one button,
  out to auth.vesopa.com, back signed in. Adding a member of staff sends them a
  Vesopa invitation, and with Vesopa-only on it stops asking a manager to
  invent a password for a door that is not there.
* **QR menu** — the mark and "Continue with Vesopa" above "Continue as guest".
  Guest stays the default and stays first-class.
* **Till and kitchen screen** — the device hand-off, with loopback still
  registered so an older build keeps working. Both draw the same button as the
  back office: the Vesopa mark, lime on black, and the words "Continue with
  Vesopa" to the letter.

**The shell**

* **No browser loading bar.** Links already went through the router; forms do
  now too. A redirect from a route that sees `x-vesopa-nav: 1` comes back as
  `204` with the address in `X-Vesopa-Location` instead of a `303` that `fetch`
  would follow silently — so the router always knows where the server sent it,
  and only a hand-off to another origin is a real navigation.
* **No blue box round the heading on iPad.** The router focuses the new page's
  `h1` so a screen reader is told the page changed; Safari drew its focus
  rectangle around it. The announcement stays, the rectangle goes.

#### The rules the owner asked for, and where each one lives

| Rule | Where |
|---|---|
| One Gmail per account while active; free again once revoked; history kept | A **database index**, not application code — `user_identities.active_flag`, proven by `schema/verify-uniqueness.sql` |
| The login page is the registration page | `src/routes/auth.js`, `views/login.ejs` |
| Email first, phone second | `views/login.ejs` |
| New email verified once; a provider's email not re-verified | `src/routes/social.js`, `identity.findLinkCandidate` |
| Password offered after verification, never required | `/account/security` |
| Remember me on this device | `src/sessions.js` — buys a longer session and skipping the **second** factor, never the first |
| Applications isolated, roles inside them | `application_members` + `application_roles`; one EPOS application with roles, a separate one for the menu |
| Compact or extended sign-in layout, chosen by an admin | `src/settings.js`, `/admin` |

---

### 5. Traps that have already cost time

Each of these has caused a real failure here. They are not hypothetical.

**`CREATE TABLE IF NOT EXISTS` does nothing to a table that exists.** Adding a
column to `schema.sql` changes nothing on a database that has been created once,
and the deploy reports "ok". A new column goes in **both** `schema.sql` (for a
fresh database) **and** a numbered migration using `vesopa_add_column` (for the
ones that exist). Symptom: `Unknown column` from a query that works locally.

**EJS tags do not nest.** Writing `<%= x %>` inside a `<% /* comment */ %>`
block stops the file compiling — and if the page is on a rare path, nothing
catches it until a real person hits it. That happened, on the account-linking
interrupt, discovered by a live Google sign-in. `test/views.test.js` now checks
every template, and `deploy.py` **will not restart the app** if one fails.

**Every string column pins `COLLATE utf8mb4_general_ci`.** A bare `utf8mb4` on
this MariaDB resolves to a collation that does not compare against `general_ci`,
so a query works locally and silently matches nothing in production. The one
exception is `user_identities.identifier_norm`, which is **`utf8mb4_bin`** on
purpose: provider subject ids are case-sensitive, and folding them would collide
two different people onto one account.

**It is the *proxy* template that must be `NodeJS`, not the web template.**
`v-change-web-domain-tpl` answers *"NodeJS web template doesn't exist"*, which
reads like a missing file and is a wrong command. Use
`v-change-web-domain-proxy-tpl`.

**Mail goes to `panel.vesopa.com:25`, not `localhost`.** exim offers STARTTLS
with a certificate for its own hostname, so `localhost` fails verification with
"Hostname/IP does not match certificate's altnames" — which reads like a broken
mail server and is a name mismatch.

**pm2 is per Hestia user.** Every command must go through
`su - vesopasoftware -c 'PM2_HOME=/home/vesopasoftware/.pm2 pm2 …'`. As root you
start a second daemon and the two fight over the port.

**Shell scripts must be LF.** Editing one with Python on Windows writes CRLF and
bash on the server reports `$'\r': command not found`, which looks like a syntax
error in correct code.

**A direct child of `<body>` needs `width: 100%`.** `body` is a column flexbox;
`margin: 0 auto` on a child overrides the stretch and shrinks it to its content.
That is why the site header once sat marooned in the middle of the page.

**Never assume a browser quirk is a bug in the code.** Microsoft answers
`prompt=none` with an HTML hand-off page rather than an HTTP redirect; GitHub
double-encodes the redirect URI inside `return_to`. Both looked like broken
integrations and were correct behaviour.

---

**A `<img>`'s `width`/`height` attributes beat `aspect-ratio`.** The attributes
should be there — they reserve the space and stop the page jumping — but with a
CSS `width` set and no CSS `height`, the ATTRIBUTE height wins and the ratio
never computes. The hero rendered 460×768 instead of 460×288. `height: auto` is
the fix, and its absence looks exactly like the ratio being ignored.

**Equal specificity means source order decides, and source order moves.** The
back-office wordmark rendered 358px wide on a 414px screen because
`.lockup-light { max-width: 100% }` came later than
`.login-logo { max-width: 148px }`. The served stylesheet said one thing and the
element said another, which is the shape of every specificity bug. Settle it
with a two-class selector, not with where the block sits.

**`\s` inside a JavaScript template literal is not an escape.** It collapses to
a bare `s`, so a regular expression built from one silently matches nothing.
This was got wrong three times in a row in one afternoon, each time presenting
as a CSRF failure rather than as a pattern that never matched. Use a regex
LITERAL, or `indexOf`.

**A disabled checkbox is not submitted.** A setting shown as on-but-locked
therefore vanishes the moment somebody presses Save on that page — a setting
switched off by looking at it. Carry it through in a hidden field.

**A grid item with `margin-inline: auto` is sized to its content.** It does not
stretch, so `max-width` caps nothing and one wide child makes the whole column
wider than its track. `width: 100%` alongside is what makes the cap mean
anything.

**`ratelimit.hit` answers `{ allowed }`, not `{ ok }`.** Checking the wrong
property made every password attempt read as blocked, including the right one.

**Revoking a connected app must not remove the membership.** Consent is "this
application may act for me"; membership is "this person works here". Removing
both meant disconnecting the till locked somebody out permanently, because the
till does not allow self-enrolment. Found by a smoke test on its second run,
which is the only way that kind of bug ever shows up.

### 6. Credentials

All of them live in **`.env.claude-tools`** at the repository root, gitignored —
secrets as strings, credential files as absolute paths. The running application
reads its own `.env` on the server; `vesopa_auth/.env` is a copy of that, pulled
down with `auth_ssh.py get "@app/.env"`, also gitignored.

**Two Microsoft registrations exist and their secrets are not interchangeable.**
`VESOPA_AUTH_MICROSOFT_*` is the app "Vesopa" (`335a71ee…`), the identity
provider. `MS_STORE_*` / `VESOPA_EPOS_MICROSOFT_*` is "VesopaEPOS"
(`6ef0452e…`), the Microsoft Store submission client. Using the wrong one fails
with `AADSTS7000215`, which says only "invalid client secret".

Never print a secret into command output, a commit message, or a file that is
not gitignored — and scrub provider error bodies before showing them, because an
error can quote the credential back.

---

### 7. What is left

In the order it should be done.

**1. Rotate the shared password.** It was a plain-text constant in
`vesopasoftware/server/seed.js`, this repository is **public**, and it is in the
git history — which is public too. It is the same string as the auth database
user, the `info@vesopasoftware.com` login and the mail accounts. Nothing in the
code fixes that; only changing the password does.

**2. Set the reCAPTCHA keys.** The code is written and off:
`RECAPTCHA_SITE_KEY` and `RECAPTCHA_SECRET_KEY` in `.env`, with
`RECAPTCHA_THRESHOLD` defaulting to 0.5. Nothing on the page changes until both
are present.

**3. The Microsoft platform, if it moves again.** The callback must be
registered under **Web**, not "Single-page application" — an SPA registration
makes the whole client public and its codes redeemable only from a browser,
which a server can never do. `smoke-social.js` now detects it with no user at
all.

**4. Card authorisation.** Deliberately not built: the schema records a brand,
four digits, an expiry and a provider token, and there is no code path to money.
When it is built, it belongs at the gateway.

**5. Migrate the remaining products.** The back office, the till and the menu
are done. The hosting panel has `smoke-panel-sso.js` passing and its own flag.

**6. Outstanding, not code:** the ICO registration number, and Microsoft's
verified-publisher status.

### 8. If you change one thing, know this

The riskiest surface is not the cryptography — that is standard and tested. It
is **the moment an identifier is matched to a person**. Read
`src/identity.js` and `src/normalise.js` before touching anything that decides
who somebody is, and keep these three:

1. **A matching email never silently links an account.** An attacker registers
   your address, never verifies it, and waits for you to arrive via Google.
2. **Unlinking the last way in is refused.** An account nobody can reach is a
   permanent support ticket and a takeover route.
3. **The uniqueness rule is an index, not a query.** A `SELECT` then an `INSERT`
   lets two people registering in the same second both succeed.
