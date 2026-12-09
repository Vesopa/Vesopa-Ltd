# vesopasoftware.com (Vesopa Software company site and client portal)

`vesopasoftware/` is the company website of Vesopa Software Ltd and its client
portal, served by one Node/Express app. The public half (`site/`) is a static,
scroll-driven page: one WebGL particle field that morphs through a shape per
section, video backdrops, the five Vesopa apps, Vesopa Go, the Pontardawe RFC
case study, the Metric Group built-to-order case study, a quote builder and a
contact form, plus the "Vesopa AI" chat dock. The private half (`server/`) is the
client portal at `/portal`: customer accounts and teams, projects, files, a
live message thread, quotes, invoices, recurring billing, an admin panel and
the GitHub webhook receiver. Visitors are prospective clients; portal users are
Vesopa staff and clients (Metric Group is the first). It is live at
<https://vesopasoftware.com> (since 2026-08-31) on the Vesopa Cloud box
(`root@34.63.118.67`, Hestia user `vesopasoftware`), port 20002, pm2 process
`vesopasoftware.com`, database `vesopasoftware_portal`. Locally it runs on port
5090. package.json has no version field (private package); there is no
release number, only git history.

## How it fits with the other Vesopa apps

- **auth.vesopa.com** (`vesopa_auth/`): "Continue with Vesopa" sign-in to the
  portal through OpenID Connect (`server/lib/vesopa-oidc.js`,
  `server/routes/vesopa-sso.js`). The client is registered by
  `vesopa_auth/schema/schema_026_vesopasoftware_portal_client.sql`. Off until
  `VESOPA_AUTH_CLIENT_ID` and `VESOPA_AUTH_CLIENT_SECRET` are set.
- **go.vesopa.com** (`vesopa_go/web/site/`): its "Ask anything" dock
  (`js/ask.js`) posts to this server's `/api/ai` with `site: "go"`; the answers
  come from `server/lib/go_site_ai.js`, and CORS lets only
  `https://go.vesopa.com` through.
- **Shared AI client**: `server/lib/vesopa_ai.cjs` is a synced copy. The
  canonical file is `shared/ai-client/vesopa_ai.js`; `tool/sync-ai-client.sh`
  copies it here and into `vesopa_hosting/src/ai/vesopa_ai.js`, and
  `shared/ai-client/test` fails if a copy drifts. Edit the canonical one.
- **DeepSeek / Gemini**: `/api/ai` calls DeepSeek (`deepseek-flash`) with
  Gemini as backup. Keys are server-side only (`.env`).
- **GitHub**: the repository's webhook posts to
  `https://vesopasoftware.com/webhooks/github`; the admin portal shows workflow
  results, pull requests and releases.
- **Legal pages**: `tool/make_legal_pages.py` (repo root, content in
  `tool/legal_content.py`) writes the policy pages here and on vesopaepos.com
  and go.vesopa.com, plus the app trader pages `site/apps/vesopa-go.html` and
  `site/apps/pontardawe-rfc.html`. `tools/pages.mjs` builds the older document
  pages (support, terms, privacy, cookies, deletion).
- **Shared cookie notice**: `site/vesopa-cookies.js` and `.css`, one notice for
  every Vesopa site (`tool/deploy_websites_cookie_notice.py`).
- **Microsoft Store**: `site/js/store.js` links the five Windows apps by Store
  product ID.
- **Sales material**: `documents/Vesopa.*` and the square catalogue reuse this
  site's lossless screenshots (`site/assets/screenshots/`).
- **Brand**: this site is the brand reference for every Vesopa logo: ink
  `#0B0E0A`, lime `#A5C715`, deep lime `#5E7A0E`, paper `#F2EFE6`, slate
  `#2A312B`; Archivo for headings, Martian Mono for labels.
- **Mail**: the box's own exim on 127.0.0.1:25, relayed through SMTP2GO (GCP
  blocks outbound 25). See the traps under Handover notes.
- **Links in**: the café site in `allsportcatering_website/` (moving to
  scrumvcafe.site, 2026-12-08) has a "Powered by Vesopa" footer badge linking
  here. It is a plain link, not an API connection. That site lives under the
  info@vesopasoftware.com Hestia account, but it is a separate app.
- **No other code links**: the server does not call admin.vesopa.com, the
  back office, cloud.vesopa.com or any payment provider.

## APIs and connections

Public base URL `https://vesopasoftware.com` (nginx, then the Node app on port
20002). Locally `http://localhost:5090` (`PORT`, `BASE_URL`). Mount order and
prefixes are in [server/index.js](server/index.js).

### What this server serves

| Prefix / path | Main endpoints | Who calls it | Auth | Code |
| --- | --- | --- | --- | --- |
| `/webhooks/github` | `POST` (GitHub deliveries) | GitHub | `X-Hub-Signature-256` HMAC with the site's secret (`github_webhook` table, or `GITHUB_WEBHOOK_SECRET`, which wins); no secret means every delivery is refused | [server/routes/github.js](server/routes/github.js), [server/lib/github.js](server/lib/github.js) |
| `/api` (public) | `GET /api/pricing`, `POST /api/estimate`, `POST /api/quote`, `POST /api/contact`, `POST /api/data-request` | the site's own `js/forms.js` and the deletion page | anonymous; before CSRF; rate limiter and honeypot | [server/routes/public.js](server/routes/public.js) |
| `/api/ai` | `POST /api/ai` (SSE stream), `GET /api/ai/status`, `GET /api/ai/sessions`, `POST /api/ai/forget` | `site/js/ai.js`; go.vesopa.com's `js/ask.js` (CORS answered only for `https://go.vesopa.com`, `site: "go"`) | anonymous visitor id; daily spend cap `AI_DAILY_CAP_USD` | [server/routes/ai.js](server/routes/ai.js), [server/lib/go_site_ai.js](server/lib/go_site_ai.js) |
| `/portal` (auth) | `/login`, `/register`, `/logout`, `/forgot`, `/reset/:token`, `/invite/:token`, `/notifications.json` | browsers | session cookie `vesopa.sid` (`SESSION_SECRET`), CSRF from here on | [server/routes/auth.js](server/routes/auth.js) |
| `/portal/auth/vesopa` | `/start`, `/callback` (Continue with Vesopa) | browsers, redirected back by auth.vesopa.com | OIDC; 404 unless `VESOPA_AUTH_CLIENT_ID` and `VESOPA_AUTH_CLIENT_SECRET` are set | [server/routes/vesopa-sso.js](server/routes/vesopa-sso.js) |
| `/portal` (customer) | dashboard, `/projects` (messages, files, tasks), `/files/:id`, `/quotes` (accept/decline), `/invoices` (pdf, pay, pay-batch), `/billing-details`, `/team`, `/account` | signed-in clients | session + `org_role` rules in [server/lib/permissions.js](server/lib/permissions.js) | [server/routes/customer.js](server/routes/customer.js) |
| `/portal/admin` | dashboard, `/quotes` (offer, convert), `/projects` (updates, links, members, charges), `/invoices` (new, send, payments, void), `/subscriptions` (run sweep), `/customers`, `/enquiries`, `/staff`, `/mail` | Vesopa staff | session, staff role | [server/routes/admin.js](server/routes/admin.js) |
| `/portal/admin/github` | webhook set-up page, secret (`POST /secret`), workflow results, pull requests, releases, events | Vesopa staff | session, staff role | [server/routes/github.js](server/routes/github.js) |
| `/portal/ws` | websocket (live thread, notifications, GitHub events) | portal pages (`server/public/portal.js`) | same session cookie, checked on upgrade | [server/lib/realtime.js](server/lib/realtime.js) |
| `/portal/static` | `portal.css`, `portal.js` | portal pages | none | [server/index.js](server/index.js) |
| `/` | the static site (`site/`), with HTTP Range (206) for video | everyone | none | [server/index.js](server/index.js) |

### What it connects to

| Service | Host | Direction | Auth (names only) | Code |
| --- | --- | --- | --- | --- |
| MySQL / MariaDB (portal data and sessions via express-mysql-session) | live: MariaDB 11.8 on the Cloud box, database `vesopasoftware_portal`; local: MAMP MySQL 5.7 `127.0.0.1:3306`, database `vesopa_portal` (default) | server to database | `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME`, `DB_SOCKET` in `.env` | [server/lib/db.js](server/lib/db.js), [server/lib/config.js](server/lib/config.js) |
| auth.vesopa.com (Vesopa Auth, OIDC) | `https://auth.vesopa.com` (`/oauth/authorize`, `/oauth/token`, `/jwks.json`) | browser redirected there; server calls token and JWKS | `VESOPA_AUTH_CLIENT_ID`, `VESOPA_AUTH_CLIENT_SECRET`, `VESOPA_AUTH_ISSUER`, `VESOPA_AUTH_REDIRECT_URI`; client row from `vesopa_auth/schema/schema_026_vesopasoftware_portal_client.sql` in `vesopasoftware_authdb` | [server/lib/vesopa-oidc.js](server/lib/vesopa-oidc.js), [server/routes/vesopa-sso.js](server/routes/vesopa-sso.js) |
| DeepSeek (AI dock, main) | `https://api.deepseek.com`, model `deepseek-flash` | server to DeepSeek | `DEEPSEEK_API_KEY` | [server/lib/vesopa_ai.cjs](server/lib/vesopa_ai.cjs), [server/routes/ai.js](server/routes/ai.js) |
| Google Gemini (AI dock, backup when DeepSeek is down) | `https://generativelanguage.googleapis.com/v1beta/openai` | server to Google | `GEMINI_API_KEY` | [server/lib/vesopa_ai.cjs](server/lib/vesopa_ai.cjs) |
| GitHub | github.com (repository webhook settings) | GitHub to this server only; the server makes no GitHub API calls | webhook secret (`github_webhook` table or `GITHUB_WEBHOOK_SECRET`) | [server/routes/github.js](server/routes/github.js) |
| go.vesopa.com | static site on the Cloud box | its browser page calls `/api/ai` here | none; CORS origin check | [server/routes/ai.js](server/routes/ai.js) |
| Mail (exim, then SMTP2GO) | live: exim on `127.0.0.1:25`, relayed by SMTP2GO; local: `MAIL_MODE=mock` writes to the `email_log` table only | server to mail relay | `MAIL_MODE`, `MAIL_FROM`, `MAIL_ADMIN`, `SMTP_HOST`, `SMTP_PORT`, `SMTP_SECURE`, `SMTP_USER`, `SMTP_PASS` | [server/lib/mail.js](server/lib/mail.js) |
| Payments | none; `PAYMENT_MODE` is `mock` (settles at once) or `off` (admin settles) | none | `PAYMENT_MODE`, `CURRENCY`, `TAX_RATE` | [server/routes/customer.js](server/routes/customer.js) |
| Google Fonts | `fonts.googleapis.com`, `fonts.gstatic.com` | visitor's browser | none | [site/index.html](site/index.html) |
| Microsoft Store | `apps.microsoft.com`, `ms-windows-store://` | visitor's browser (links only) | none | [site/js/store.js](site/js/store.js) |
| Gemini image models (build-time only) | Google AI | `tools/gen.mjs` on a developer machine | `GEMINI_API_KEY` in `tools/.env` (gitignored) | [tools/gen.mjs](tools/gen.mjs) |
| Cloud box SSH (deploys) | `root@34.63.118.67` | GitHub Actions or office PC to box | `VESOPA_SSH_PASSWORD` (GitHub secret) or `.env.claude` on the PC | [../tool/deploy_vesopasoftware_files.py](../tool/deploy_vesopasoftware_files.py) |

## Structure

```
vesopasoftware/
├── package.json            scripts and dependencies (Express, EJS, mysql2, ws, nodemailer, multer, lottie-web; Playwright for the driver)
├── .env.example            documented shape of .env (port, MySQL, sessions, mail, payments, AI, Continue with Vesopa); .env itself is gitignored
├── .gitignore              keeps .env, tools/.env, uploads/, logs/, shots*/, render frames and Veo sources out of git
├── .claude/skills/run-vesopasoftware/SKILL.md   the full run/production/gotchas guide (610 lines); read it before changing the site
├── site/                   the public web root, served by express.static (no build step, no framework)
│   ├── index.html          the homepage: sections s0, epos, kitchen, display, express, loyalty, apps, go, online, story, cloud, auth, stack, partners, live, builds, how, quote, contact, mark
│   ├── css/                site.css (spine and layers), sections.css (section scenes), page.css (document pages)
│   ├── js/                 site.js (scroll spine, morphs), particles.js (shape builders), device.js (device tiering), stage.js (backdrops, screenshots),
│   │                       loader.js (the way in), wordmark.js (V that becomes VESOPA), hero.js, ambient.js, stars.js, scenes.js, motion.js (Lottie),
│   │                       audio.js (synthesised room tone), forms.js (quote builder, contact form), ai.js (Vesopa AI dock), store.js (Microsoft Store links)
│   ├── js/vendor/          three.min.js, lottie.min.js
│   ├── assets/             what ships (~46 MB): video/ (two encodes per clip), still/, story/, tile/, particles/ (mattes), photo/, screenshots/,
│   │                       live/ (Go and Pontardawe pictures, store badges), partners/ (Dojo, Stripe, Teya), motion/ (rebranded Lottie), motion_graphics/ (stock Lottie sources)
│   ├── apps/               trader pages: vesopa-go.html, pontardawe-rfc.html
│   ├── privacy, terms, cookies, refund, support, legal, company, complaints, international, acceptable-use, payments-security, data-deletion, delete-my-data .html
│   ├── vesopa-cookies.js/.css   shared cookie notice
│   └── robots.txt, sitemap.xml, site.webmanifest, favicon.ico
├── server/                 the Node app (ESM): site + portal + websockets on one origin
│   ├── index.js            Express set-up: GitHub webhook first (raw body), then /api (public + AI, before CSRF), CSRF, /portal routes, static site, errors; starts the billing sweep
│   ├── schema.sql          portal schema (utf8mb4_unicode_ci); setup-db.js creates the database and applies it; seed.js loads demo data (development only)
│   ├── routes/             public.js (/api/pricing, /estimate, /quote, /contact, /data-request), ai.js (/api/ai, /ai/status, /ai/sessions, /ai/forget),
│   │                       auth.js (login, register, forgot, reset, invite), vesopa-sso.js (Continue with Vesopa), customer.js (client dashboard, projects, files,
│   │                       quotes, invoices, team, account, pay), admin.js (dashboard, customers, enquiries, quotes, projects, invoices, subscriptions, staff, mail log),
│   │                       github.js (POST /webhooks/github and /portal/admin/github)
│   ├── lib/                config, db (pool, migrate), auth (sessions, CSRF), permissions (org_role rules), pricing (quote model), invoices (recalc),
│   │                       billing (invoicing + subscription sweep), invoice-pdf/invoice-render/pdf (own PDF writer), mail (nodemailer, mock mode),
│   │                       notify + realtime (websocket channel), timeline, uploads (multer), zip (lists .zip contents), onboarding (accounts opened for clients),
│   │                       github (signature check, event meaning), vesopa-oidc (OIDC client), vesopa_ai.cjs (shared AI client copy), go_site_ai.js (go.vesopa.com facts)
│   ├── views/              EJS: admin/, auth/, customer/, partials/, error.ejs
│   ├── public/             portal.css, portal.js (served at /portal/static)
│   ├── scripts/add-client-metric.js   onboards Metric Group (organisation, Matt Hammond's account by invite link, the "Metric Membership app" project)
│   └── test/               node:test suites: github.test.js, go-site-ai.test.js, vesopa-sso.test.js
├── tools/                  site tooling: drive.mjs (Playwright driver: check, shots, steps, morphs, video, eval), gen.mjs + recipes.json (Gemini image recipes),
│                           optimise.sh (masters/ to site/assets/), encode-video.mjs (lg/sm encodes), faststart.py (lossless moov move), rebrand-lottie.mjs,
│                           pages.mjs (document pages), serve.py (threaded static server, site/ only), _v.mjs (one-off bottom-of-page shot)
├── masters/                source art, never served (~122 MB): still/, story/, tile/, particles/ (product + matte + depth), video/ (start frames), video-orig/, og-src.png
├── vesopa-asset-brief.md   2026-08-31 asset and production brief for the site (sections, imagery, what was needed)
├── vesopa-command-pack.md  every image/video generation prompt, assembled per tool
├── vesopa-video-orders.md  the four MiniMax Hailuo cinematic clips (V1, V3, V5, V6) with exact prompts
├── vesopa-video-orders-2.md the nine follow-up image-to-video clips (C1-C9)
├── vesopa-skeleton.html    the first scroll-spine prototype (three.js r128), kept for reference
└── last-responsed.md       a saved design reply on morph targets (matte + depth instead of meshes)
```

Generated, not in git: `node_modules/`, `uploads/` (real client files),
`logs/` (AI usage per day), `shots*/` (driver screenshots),
`site/assets/video_frames/`, `masters/gen/`, `masters/video/*.mp4`.

## Build, run, test and deploy

Full detail, including every trap, is in
[.claude/skills/run-vesopasoftware/SKILL.md](.claude/skills/run-vesopasoftware/SKILL.md).

```bash
npm install
npx playwright install chromium     # for tools/drive.mjs
cp .env.example .env                # then edit; never commit .env
npm run db:setup                    # create the database and apply server/schema.sql
npm run db:seed                     # demo data, development only; set SEED_ADMIN_PASSWORD first
npm start                           # site + portal + websockets on :5090
npm run dev                         # same, with node --watch
npm test                            # node --test server/test/*.test.js
node tools/drive.mjs check          # WebGL up, field rendered, no broken links
npm run serve                       # static site/ only on :5080 (no /api, no Range); layout work only
```

Assets: `node tools/gen.mjs` (needs `tools/.env` with the Gemini key),
`./tools/optimise.sh`, `node tools/encode-video.mjs`,
`node tools/rebrand-lottie.mjs`, `node tools/pages.mjs`.

Deploy (no build step; files are copied to the live app folder
`/home/vesopasoftware/web/vesopasoftware.com/private/nodeapp`):

- **GitHub Actions "vesopasoftware.com - files"**
  ([../.github/workflows/vesopasoftware-site.yml](../.github/workflows/vesopasoftware-site.yml)):
  run it with paths relative to `vesopasoftware/`, separated by spaces
  (e.g. `site/index.html server/routes/ai.js`). It runs
  [../tool/deploy_vesopasoftware_files.py](../tool/deploy_vesopasoftware_files.py):
  backup to `/home/vesopasoftware/backups/vesopasoftware-<stamp>.tgz`, upload
  only the named files, restart pm2 only if a `server/` file changed, check the
  home page answers 200. Refuses paths with `..`, `.env` or a leading `/`. The
  office PC can run the same script. Standing rule: every workflow runs from
  GitHub Actions and changes reach main through a pull request.
- **Continue with Vesopa switch-on**:
  [../tool/deploy_client_area_vesopa_connect.py](../tool/deploy_client_area_vesopa_connect.py)
  (`--apply`): backup, applies schema_026 on auth.vesopa.com, mints the client
  secret as the owning user, writes the `VESOPA_AUTH_*` lines into the live
  `.env`, restarts.
- **Full rsync** (from the skill): rsync the folder without node_modules,
  .git, masters, shots, .env, video_frames, motion_graphics and uploads, then
  `npm ci --omit=dev` and `pm2 restart vesopasoftware.com --update-env` as the
  `vesopasoftware` user with `PM2_HOME=/home/vesopasoftware/.pm2`.
- **Mail routing**:
  [../tool/route-vesopasoftware-com-by-mx.py](../tool/route-vesopasoftware-com-by-mx.py)
  (2026-10-05) makes mail the box sends to @vesopasoftware.com go out by MX to
  Google Workspace instead of the box's local mailbox.
- [../RELEASING.md](../RELEASING.md) does not cover this site.

## Status

Done and live (dates from git and docs):

- 2026-08-31: site live at vesopasoftware.com (scroll spine, particle field, asset pipeline).
- 2026-09-01: client portal and the video pipeline's output.
- 2026-09-02: support, terms, privacy, cookies and a data-deletion request that reaches a person.
- 2026-10-03: menu and loyalty sections, built-to-order case study naming Metric Group, client area quotes/milestones/product links, Metric Group onboarding script, shared cookie notice, Vesopa AI on DeepSeek with real links and follow-up questions, Continue with Vesopa code (switch-on is a separate deploy, see below).
- 2026-11-08: no cryptocurrency on the site; Dojo, Stripe and Teya shown as payment partners (Barclaycard Smartpay mentioned for the online menu); Pontardawe RFC live case study (both stores, live menu, website); Vesopa Go with Tap to Pay; full policy set and app trader pages.
- 2026-11-21: link to the per-venue Vesopa AI (go.vesopa.com/ai) removed (#24).
- 2026-11-22: GitHub webhook receiver and admin page merged to main (#84).
- 2026-11-27: go.vesopa.com "Ask anything" server side (`go_site_ai.js`, `/api/ai` with `site: "go"`) merged to main (#72); dependency bumps (#86, #91, #92, #97).

## What's left

- [ ] Put the go.vesopa.com "Ask anything" server files live: run "vesopasoftware.com - files" with `server/lib/go_site_ai.js server/routes/ai.js`, then "Go - site" live. Built and on main, not deployed per the request log. Source: docs/OWNER-REQUESTS.md (Vesopa Go), 2026-11-26. Waits on: owner's OK.
- [ ] GitHub webhooks: confirm the receiver is deployed, then the owner adds the webhook in GitHub (payload URL `https://vesopasoftware.com/webhooks/github`, application/json, secret from Admin portal > System > GitHub, SSL on, everything). Until a secret is set every delivery is refused. Built 2026-11-22 (#84); live deploy not confirmed. Source: docs/OWNER-REQUESTS.md (vesopasoftware.com), 2026-11-22. Waits on: owner.
- [ ] Continue with Vesopa on `/portal`: confirm `tool/deploy_client_area_vesopa_connect.py --apply` has been run (button is hidden and `/portal/auth/vesopa/*` is 404 until it is). Code since 2026-10-03; live state not verified. Source: git 007780dd, 2026-10-03. Waits on: code/owner.
- [ ] Social links in the footer and schema.org `sameAs` (instagram/x/reddit/quora/facebook vesopasoftware). Not present in `site/index.html`. Source: docs/plans/2026-10-24-cashback-subscriptions-hardware.md item 5, 2026-10-24. Waits on: code.
- [ ] Show the pricing plans and the hardware shop on vesopasoftware.com as well as vesopaepos.com. Not on the site now. Source: same plan items 3 and 4, 2026-10-24. Waits on: code (owner to confirm still wanted).
- [ ] Website refresh items not yet on this site: "accredited" badges for Dojo, Teya and Barclaycard (partners section shows Dojo, Stripe, Teya logos only); cashback and white-label member app (Watch, Wallet) feature sections; current screenshots of every app (till 1.16.x, back office, member app, menu). Source: same plan item 8, 2026-10-24. Waits on: code.
- [ ] Portal payments have no real gateway: `PAYMENT_MODE` is only `mock` or `off`, so clients cannot pay invoices online. Live setting not verified. Source: server/lib/config.js, server/routes/customer.js. Waits on: owner decision (Stripe is already used on vesopaepos.com), then code.
- [ ] Sales catalogue (`documents/Vesopa.*`, uses this site's screenshots): tagline TBC, Pontardawe RFC's approval to be named as a case study, domain and hosting prices, and a check that plan prices match vesopaepos.com/pricing. Source: docs/OWNER-REQUESTS.md (Sales material), 2026-11-21. Waits on: owner.
- [ ] Update the run skill's "Vesopa AI" section: it still says Grok 4.3 on Azure AI Foundry, but `server/routes/ai.js` uses DeepSeek with Gemini backup since 2026-10-03, and the morph-target lists in the skill disagree with each other. Source: code vs SKILL.md. Waits on: code (docs).
- [ ] Nine follow-up clips C1-C9 (`vesopa-video-orders-2.md`): clips with the story and still slugs are in `site/assets/video/`; check each C-clip against the brief before calling it done. Not verified. Waits on: code.

## Handover notes

Kept from the run skill and the request log so they are not lost:

- `v-add-nodejs-app` writes a CommonJS `ecosystem.config.js`, but this package
  is ESM, so pm2 dies silently. The real config is `ecosystem.config.cjs` on the
  server with a `.js` shim beside it. Never re-run the Hestia provisioner to
  restart: it regenerates the ecosystem file and `.env`.
- Hestia creates the database as `utf8mb4_uca1400_ai_ci` on MariaDB 11.8.
  `ALTER DATABASE ... COLLATE utf8mb4_unicode_ci` before any table exists.
  Locally the schema targets MAMP's MySQL 5.7 (127.0.0.1:3306); do not copy it
  to MariaDB unchanged.
- Mail goes through the box's exim on 127.0.0.1:25, relayed by SMTP2GO.
  `lib/mail.js` skips the certificate check for loopback only; without that
  every message failed silently while visitors still saw a confirmation page.
  The skill names `software@vesopa.com` as sender; `.env.example` uses
  `info@vesopasoftware.com`. On 2026-10-24 SMTP2GO bounced From
  vesopasoftware.com (unverified); per notes of 2026-11-08 the domain is now
  verified. Check the exim mainlog if mail goes missing.
- `public_html` is not served: every request reaches the Node app, so static
  files must live in `site/`.
- `seed.js` was not run in production. Create accounts directly and give
  every customer an `org_id` and `org_role`, or `lib/permissions.js` silently
  denies billing and team (`loadUser` must select both columns).
- `/api/quote` and `/api/contact` sit before the CSRF guard on purpose
  (anonymous, posted from static HTML, protected by rate limit and honeypot).
  Everything after `app.use(csrf)` carries authority.
- Uploads live in `uploads/` outside the web root and are served only through
  `/portal/files/:id`, which re-checks access.
- Money is never incremented in place: `lib/invoices.js recalc()` rewrites
  totals from items and settled payments. The subscription sweep runs on boot
  and daily and raises every invoice it owes.
- Vesopa AI: keys server-side only, no personal data sent, only `user` and
  `assistant` roles cross, usage (counts and cost, not words) logged to
  `logs/ai-usage-YYYY-MM-DD.jsonl`, spending stops at `AI_DAILY_CAP_USD` a day.
  With no keys the dock does not mount.
- The V must stay the last morph target; new shapes go before it and the
  `data-shape` numbers after it move up.
- Every new clip needs `tools/encode-video.mjs` (faststart, no audio,
  yuv420p) and `drive.mjs video`. Hailuo writes the index last, which is why
  clips once failed on phones only. Leave `data-clip` off until the file exists.
- Never run image generation in parallel; the image API returns JPEG whatever
  the file name (gen.mjs converts to PNG).
- Standing rule (docs/OWNER-REQUESTS.md): do not change Exim, Hestia or the
  mail set-up on the live box; act as a panel user.
