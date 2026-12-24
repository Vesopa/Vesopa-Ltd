# Metric Membership

Metric Membership is a white-label membership product that Vesopa built for
**Metric Group** (METRIC Group Ltd, metricgroup.co.uk), a UK parking and ANPR
company. Drivers sign in with Continue with Vesopa and register their car
registrations. Metric's ANPR cameras then open the barrier for those cars on
the way in and out. Metric's staff run members, cars, sites and gates from a
staff console.

- Members' web app: https://metric.vesopa.com
- Staff console: https://metric.vesopa.com/admin
- Microsoft Store: Store ID `9NTLR9S47K4W`, https://apps.microsoft.com/detail/9NTLR9S47K4W
- Server: the Cloud box (34.63.118.67), Hestia user `vesopasoftware`, pm2
  app `metric.vesopa.com`, port 5085.
- Versions: the app is **1.0.1+2** (`app/pubspec.yaml`; Store package
  `msix_version` 1.0.1.0). The server is **1.0.0** (`server/package.json`,
  package name `vesopa_metric_server`).

This folder is the only current source. The top-level folders
`vesopa_metric/` and `vesopa_metric_server/` are leftovers from before the
move on 2026-09-27. They hold no source code (see their READMEs).

| Folder | What |
| --- | --- |
| [`app/`](app/) | Member app, Flutter (web, Windows, Android, iPhone). See [app/README.md](app/README.md) |
| [`server/`](server/) | API, camera webhook, staff console (`/admin`), Node. See [server/README.md](server/README.md) |
| [`DESIGN.md`](DESIGN.md) | The design system both share: colours, type, spacing, components |
| [`handover/`](handover/) | The handover pack for Metric and the email to Matt Hammond |
| [`store/`](store/) | Microsoft Store listing text, artwork and screenshots |

## How it fits with the other Vesopa apps

- **Vesopa Auth (auth.vesopa.com)** signs in members and staff. The app and
  the console use one public PKCE client, slug `vesopa-metric`, made by
  [`vesopa_auth/schema/schema_025_metric_client.sql`](../vesopa_auth/schema/schema_025_metric_client.sql).
  The deploy applies that schema on the box.
- **Vesopa EPOS back office (backoffice.vesopaepos.com, `vesopa_server`)**
  can own the members and plans. Owner decision, 2026-10: members and plans
  live in EPOS. The back office serves the partner API in
  [`vesopa_server/src/memberships.js`](../vesopa_server/src/memberships.js),
  and Metric's server pulls from it. Partner keys are issued on Admin >
  Offices. Without `EPOS_BASE_URL` and `EPOS_PARTNER_KEY` the server runs
  standalone.
- **Metric Group UK venue**: `tool/setup_metric_venue.py` (2026-10-05) makes
  the venue on Matt Hammond's account, mirrors Metric's plans as free
  five-year EPOS plans, writes the partner key into Metric's `.env`, and
  grants Matt's account the venue apps.
- **vesopasoftware.com client area** holds the "Metric Membership app"
  project for Metric Group (`vesopasoftware/server/scripts/add-client-metric.js`)
  and the built-to-order case study.
- **Shared request log**: `server/src/activity_log.js` is synced from
  `shared/activity-log` by `tool/sync-activity-log.sh`, like every other
  Vesopa service. The app logs with `app: 'metric'` ([docs/activity-log.md](../docs/activity-log.md)).
- **Metric's ANPR cameras and barriers** call the server, or the server
  calls them. See below.
- It has its own process and database because it is one customer's product,
  not a venue feature. Its shape copies the loyalty app (`vesopa_loyalty`)
  and its server.

## APIs and connections

### What the server serves

Public base URL `https://metric.vesopa.com` (`BASE_URL`), nginx on the Cloud
box proxying to `127.0.0.1:5085` (`METRIC_PORT` in the installer, `PORT` in
`.env`). All routes are in `server/src/server.js`.

| Path | Main endpoints | Who calls it | How it is protected | Code |
| --- | --- | --- | --- | --- |
| `/` | Flutter web build (`web_app/`), `/manifest.json`, `/privacy` (302 to Metric's policy) | Browsers | Public | `server.js`, `web.js` |
| `/api/v1` | `GET /brand`, `GET /theme`, `POST /auth/vesopa`, `GET /sites`, `GET/PATCH/DELETE /me`, `GET/POST/PATCH/DELETE /vehicles`, `GET /visits`, `POST /log` | The member app (all platforms) | Bearer session token signed with `SESSION_SECRET`; rate limits | `api.js`, `session.js` |
| `/api/admin` | `/me`, `/overview`, `/members` (+ `/:id`, `/actions/approve|renew|cancel|suspend`, `/vehicles`), `/epos`, `/epos/sync`, `/settings`, `/plans`, `/sites`, `/sites/:id/gates`, `/gates/:id` (+ `/key`, `/sync`, `/open`), `/events`, `/activity` | The staff console | httpOnly cookie session; email must be in `METRIC_ADMIN_EMAILS` | `admin.js` |
| `/admin` | Console pages, `/admin/signin`, `/admin/signout` | Metric staff | Continue with Vesopa | `admin.js`, `public/admin/` |
| `/auth/callback` | OAuth return for web app and console | auth.vesopa.com (browser redirect) | PKCE state cookie | `admin.js`, `vesopa.js` |
| `/anpr/v1/gates/<key>` | `POST /event` (plate read, answers `{open}` or `OPEN`/`DENY`), `GET /allowlist` (JSON or `?format=csv`), `GET /ping` | Cameras, controllers, Metric's back office | The gate key in the path or `X-Gate-Key` header, stored hashed (`gates.key_hash`); rate limits | `anpr.js` |
| `/health` | `{"ok":true,"app":"vesopa_metric","web":true}` | Deploy script, monitor | Public | `server.js` |

### What it connects to

| Service | Host | Direction | Auth (names only) | Code |
| --- | --- | --- | --- | --- |
| MySQL/MariaDB | `127.0.0.1:3306`, database `vesopasoftware_metricdb` on the box (default `vesopa_metricdb`; tests make `metric_test`) | Server to DB | `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD` | `src/db.js`, `schema/schema.sql` |
| Vesopa Auth | `https://auth.vesopa.com` (`VESOPA_AUTH_ISSUER`): `/oauth/token`, `/.well-known/openid-configuration`, JWKS | Server and app to Auth | `VESOPA_METRIC_CLIENT_ID` (public client; optional `VESOPA_METRIC_CLIENT_SECRET`) | `src/vesopa.js`, `app/lib/platform/vesopa_sso*.dart` |
| Vesopa EPOS partner API | `EPOS_BASE_URL` (e.g. `https://backoffice.vesopaepos.com`): `GET /partner/v1/memberships/plans`, `GET` and `POST /partner/v1/memberships/members`, `POST .../members/:id/:action` | Server to back office, every 5 minutes and on staff actions | Bearer `EPOS_PARTNER_KEY` (`vpk_...`) | `src/epos.js`, `src/epos_sync.js` |
| Hikvision ANPR cameras | Each gate's `device_url` (LAN, port forward or VPN) | Server to camera (ISAPI allow-list, barrier open); camera to server (`/event`) | Digest auth with the gate's `device_user` / `device_pass` (stored in the `gates` table) | `src/adapters/hikvision.js`, `src/adapters/http.js` |
| Dahua ANPR cameras | Gate `device_url` | Server to camera (`recordUpdater.cgi` on `TrafficRedList`) and camera to server | Same, digest | `src/adapters/dahua.js` |
| Generic / Metric AI-Gate (Mi-Office, Mi-Xchange) | Gate `device_url`, or the controller pulls `/allowlist` | Both ways | Gate key; `metric_aigate` behaves as `generic` until Metric sends the Mi-Xchange document | `src/adapters/generic.js`, `src/adapters/index.js` |
| Metric Group's privacy policy | https://www.metricgroup.co.uk/privacy-policy/ | Link only | None | `src/brand.js` |
| The member app | `https://metric.vesopa.com/api/v1` (override with `--dart-define=METRIC_API=...`) | App to server | Bearer session | `app/lib/data/api.dart` |

No payment provider, mail service or third-party analytics is connected.

## Structure

```
MetricMembership/
├── README.md                this file
├── DESIGN.md                design system: navy with green as a signal colour, Plus Jakarta Sans, spacing, motion, components, phone system bars
├── app/                     Flutter member app (package name vesopa_metric)
│   ├── README.md            app notes: screens, sign-in, run and build commands
│   ├── pubspec.yaml         version 1.0.1+2, msix_config for the Microsoft Store (identity MeirionDavies.MetricMembership)
│   ├── lib/
│   │   ├── main.dart        start-up, Riverpod, theme
│   │   ├── brand.dart       MetricBrand colours, Space, Radii (tokens shared with admin.css)
│   │   ├── data/            api.dart (one API client), session.dart, activity_log.dart (batched tap/screen log), demo.dart (?demo=1 / METRIC_DEMO sample data)
│   │   ├── platform/        vesopa_sso*.dart: Continue with Vesopa (loopback on Windows/Android, in-app view on iPhone, redirect on web)
│   │   └── ui/              sign_in, scene (animated car park), home, membership_page, cars_page, visits_page, account_page, widgets, system_bars
│   ├── assets/              brand/ (Metric logos, store logo) and fonts/ (Plus Jakarta Sans, OFL)
│   ├── tool/                make_app_icons.py (launcher icons), make_store_art.py (Store tiles)
│   ├── web/                 index.html, manifest, splash.css/js, flutter_bootstrap.js
│   ├── android/             Gradle project; applicationId com.vesopa.vesopa_metric; release signed via android/key.properties (not in git)
│   ├── ios/                 Xcode project; bundle id com.vesopa.vesopaMetric
│   └── windows/             Windows runner (Store build via msix)
├── server/                  Node 20+, Express 5, MySQL (mysql2), jsonwebtoken
│   ├── README.md            the full server handover: routes, how barriers work, EPOS link, logs, run, deploy
│   ├── .env.example         every setting (names only)
│   ├── src/
│   │   ├── server.js        one process: routes, static files, error handler
│   │   ├── config.js        env settings and defaults (port 5085)
│   │   ├── api.js           member API /api/v1
│   │   ├── admin.js         staff console pages and /api/admin
│   │   ├── anpr.js          camera webhook, allow-list pull, plate read parser
│   │   ├── access.js        open-or-deny decision (status, dates, sites, fuzzy plate match, 15 s repeat guard)
│   │   ├── plates.js        plate normalising and close-read matching
│   │   ├── sync.js          allow-list push to cameras (after changes and every 5 minutes)
│   │   ├── adapters/        hikvision.js, dahua.js, generic.js, http.js (digest auth), index.js
│   │   ├── epos.js          EPOS partner API client
│   │   ├── epos_sync.js     members and plans sync with EPOS
│   │   ├── members.js       member and car rules
│   │   ├── vesopa.js        Continue with Vesopa (token exchange, OIDC discovery, JWKS)
│   │   ├── session.js       signed member/staff sessions
│   │   ├── security.js      headers and rate limiter
│   │   ├── activity.js      member/staff/camera activity log (files + activity_log table)
│   │   ├── activity_log.js  shared Vesopa request log (synced copy)
│   │   ├── brand.js, themes.js, settings.js, web.js   brand, colour themes, console settings, live manifest
│   │   └── db.js            MySQL pool
│   ├── public/              admin/ (console HTML/CSS/JS), fonts/, theme.js, holding.html
│   ├── schema/schema.sql    tables plans, members, vehicles, sites, gates, gate_plates, access_events, activity_log, settings (re-runnable)
│   ├── scripts/
│   │   ├── deploy.py              build, bundle, upload and install on the Cloud box (--check / --apply)
│   │   ├── remote-install.sh      runs on the box: DNS, Hestia domain, certificate, database, Auth client, .env first time only, npm ci, schema, pm2, health
│   │   ├── setup-admin.py         makes Metric's own administrator
│   │   ├── setup-test-account.py  Store testers' login (staff@metricgroup.co.uk)
│   │   └── seed-test-member.js    a sample member for testing
│   └── test/                metric.test.js (end to end: MariaDB, fake Auth, fake Hikvision camera), epos.test.js
├── handover/
│   ├── Metric-Membership-Handover-Pack.pdf   pack for Metric (password boxes blank in git; tool/metric_handover_pdf.py fills them on the owner's PC)
│   └── email-to-matt.txt    handover email draft to Matt Hammond (options A/B/C)
└── store/
    ├── listing.md           Microsoft Store listing text (en-GB)
    ├── store-logo-300.png   Store logo
    ├── art/                 hero, tiles and logos for the Store
    └── screenshots/         eight Store screenshots
```

Generated, not authored: `app/build/`, `app/.dart_tool/`, `app/.flutter-plugins-dependencies`,
`app/windows/flutter/ephemeral/`, `server/node_modules/`, `server/web_app/` (the web
build copied in on deploy), `server/logs/`, `server/scripts/__pycache__/`.

Repo-root tools for Metric: `tool/setup_metric_venue.py`, `tool/deploy_memberships.py`,
`tool/metric_handover_pdf.py`, and `vesopa_server/tool/invite/send-metric-invite.js`
(the invitation email).

## Build, run, test and deploy

Server (see [server/README.md](server/README.md)):

```bash
cd MetricMembership/server
npm install
npm test                 # MariaDB on 127.0.0.1 (root, no password) - makes metric_test
cp .env.example .env     # then fill it in
npm start                # or: npm run dev
```

App (see [app/README.md](app/README.md)):

```bash
cd MetricMembership/app
flutter run -d windows                                         # talks to https://metric.vesopa.com
flutter run -d chrome --dart-define=METRIC_API=http://127.0.0.1:5085
flutter build web --release --no-web-resources-cdn             # served by the server
dart run msix:create                                           # Microsoft Store package
```

Demo with sample data and nothing saved: https://metric.vesopa.com/?demo=1, or
`--dart-define=METRIC_DEMO=true`.

Deploy, from the repository root on a machine that can SSH to the Cloud box
(cloud sessions cannot reach port 22):

```bash
python MetricMembership/server/scripts/deploy.py           # check only
python MetricMembership/server/scripts/deploy.py --apply   # build the web app, bundle, install
```

It uses `VESOPA_SERVER_IP` (the Cloud box) and `VESOPA_SSH_PASSWORD` from
`.env.claude-tools` or the environment, **not** `VESOPA_SSH_HOST`, which on
some machines still names the old EPOS box. `python tool/deploy_memberships.py`
deploys the back office memberships and then runs this deploy.

There is no GitHub Actions workflow for Metric, and [RELEASING.md](../RELEASING.md)
does not cover it.

## Status

- 2026-09-27: app and server built; moved from `vesopa_metric/` and
  `vesopa_metric_server/` into this folder with the redesign; deployed to
  metric.vesopa.com on port 5085 (pinned after a port clash with Auth).
  Microsoft Store package 1.0.1.0 and listing made (Store ID 9NTLR9S47K4W).
  Android release signing set up. Privacy at `/privacy` redirects to Metric's
  own policy; barrier records kept 12 months.
- 2026-10-03: handover pack and email draft; the vesopasoftware.com case study
  names Metric Group and no longer claims the barriers open.
- 2026-10-04: EPOS link (members and plans from the back office) built.
- 2026-10-05: Metric Group UK venue setup tool and Matt Hammond's invitation,
  sent from muzahid@vesopa.com.
- 2026-11-24: dependency bump in `server/package-lock.json` (#92).
- 2026-12-08: `https://metric.vesopa.com/health` answers `ok`, and `/` and
  `/admin` return 200.
- Live on the Microsoft Store per the handover email. Not on Google Play or
  the App Store.

## What's left

- [ ] Connect the barriers. Metric must send the camera and barrier make and model per site, whether each gate calls us (decision) or holds the list (allow-list), network access and a camera API user. Source: server/README.md, 2026-09-27; git b42d5818, 2026-10-03. Waits on: Metric.
- [ ] Mi-Xchange API document for Metric's AI-Gate / Mi-Office, so `metric_aigate` stops behaving as `generic`. Source: server/README.md, 2026-09-27. Waits on: Metric, then code.
- [ ] Check the Hikvision and Dahua endpoints on the first real unit (firmware differs). Source: server/README.md, 2026-09-27. Waits on: Metric (installer), then code.
- [ ] Metric's staff emails for `METRIC_ADMIN_EMAILS`, site names and addresses, cars per member, and manual or automatic approval. Source: server/README.md, 2026-09-27; handover/email-to-matt.txt. Waits on: Metric.
- [ ] Metric's answer to the handover email: their review, and option A (Vesopa keeps running it), B (hand over) or C (remove). Source: handover/email-to-matt.txt, 2026-10-03. Sending of this email not confirmed in the repo. Waits on: Metric (owner to chase).
- [ ] Confirm EPOS mode is on in the live `.env` (`EPOS_BASE_URL`, `EPOS_PARTNER_KEY`) and that `tool/setup_metric_venue.py` ran in full. `/health` does not show it. Source: git 04f3d382, 2026-10-05; 57d9b6ff, 2026-10-19. Waits on: owner (check on the box).
- [ ] Confirm the 2026-11-24 dependency bump (#92) is deployed. Source: git 7ffc36fe. Waits on: owner / code.
- [ ] Google Play and App Store listings, if wanted. Android and iPhone builds exist; only the Microsoft Store is live. Source: handover email, 2026-10-03. Waits on: owner and Metric (decision).
- [ ] Update [app/README.md](app/README.md): it says a Store listing still needs Metric's own name reservation, but the app is listed under Vesopa's Partner Center identity. Source: this review, 2026-12-08. Waits on: code (docs).
- [ ] Decide what to do with the leftover `vesopa_metric/` and `vesopa_metric_server/` folders (no source, only generated files). Source: this review, 2026-12-08. Waits on: owner.

No TODO or FIXME comments are in the code. `docs/OWNER-REQUESTS.md` has no
Metric entries as of 2026-12-08.

## Handover notes

- Accounts: Metric's administrator is m.hammond@metricgroup.co.uk. The
  staff and Store test account is staff@metricgroup.co.uk (Alex Carter),
  which Microsoft uses to test the app; keep it. Passwords are never in git.
- Support line in the Store listing: Metric, 01793 647800.
- The installer never overwrites an existing `.env`, never calls
  `v-add-nodejs-app` (it rewrites `.env` as a stub), restarts only
  `metric.vesopa.com` by name, and never runs pm2 as root.
- Port trap (2026-09-27): the installer sources Auth's `.env` on the same box
  (Auth uses port 20003). A plain `PORT` was overwritten, pm2 moved Metric onto
  Auth's port and nginx answered 502. Only `METRIC_PORT` overrides 5085.
- The nginx upstream is the per-domain include
  `/home/vesopasoftware/conf/web/metric.vesopa.com/nodeapp.conf`, modelled on
  auth.vesopa.com's. The proxy template must be NodeJS.
- `METRIC_ADMIN_EMAILS` on the command line is written into `.env` on the
  first deploy only. After that, edit `.env` on the box.
- Barrier logic, EPOS sync rules and logs are described in full in
  [server/README.md](server/README.md).
