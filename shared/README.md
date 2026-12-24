# shared

Code that more than one Vesopa app or website needs, kept once here. Each part
is a single file with no dependencies beyond Node (or Flutter), so it can be
dropped into any service. Nothing runs from this folder: a sync script copies
each file into the apps that use it, because every app is deployed on its own
and cannot reach a sibling folder at runtime. There are no package.json files
and no version numbers here; the git history is the version.

| Part | What it is | Used by |
|---|---|---|
| [activity-log/](activity-log/) | The Vesopa activity log: what every person, till, screen and app did, with secrets redacted. A Node copy and a Dart copy | 6 Node services and 5 Flutter apps |
| [ai-client/](ai-client/) | The Vesopa AI client: every model call goes through it (DeepSeek first, Gemini as backup, daily spending cap, usage log) | 4 Node services |
| [cookie-notice/](cookie-notice/) | One cookie notice (script and style) for every Vesopa website | 5 websites |

## How it fits with the other Vesopa apps

Edit the file here, run its sync script, commit the copies with it. The tests
here fail when a copy has drifted from the file here.

| Part | Sync script | Copies |
|---|---|---|
| `activity-log/activity_log.js` | [`tool/sync-activity-log.sh`](../tool/sync-activity-log.sh) (`--check` only compares) | `src/activity_log.js` in `vesopa_server`, `vesopa_web`, `vesopa_auth`, `vesopa_hosting`, `vesopa_gift`, `MetricMembership/server` |
| `activity-log/activity_log.dart` | same script | `lib/data/activity_log.dart` in `vesopa_epos`, `vesopa_epos_kitchen`, `vesopa_epos_display`, `vesopa_express`, `vesopa_loyalty` (so also every club app built from it) |
| `ai-client/vesopa_ai.js` | [`tool/sync-ai-client.sh`](../tool/sync-ai-client.sh) | `vesopa_hosting/src/ai/vesopa_ai.js` (cloud.vesopa.com), `vesopasoftware/server/lib/vesopa_ai.cjs` (vesopasoftware.com), `PontardaweRFC/website/src/vesopa_ai.js` (pontardawerfc.com helper), `vesopa_server/src/ai/vesopa_ai.js` (Vesopa AI on admin.vesopa.com) |
| `cookie-notice/vesopa-cookies.js` and `.css` | [`cookie-notice/sync.sh`](cookie-notice/sync.sh) | `vesopa_web/public` (vesopaepos.com), `vesopasoftware/site` (vesopasoftware.com), `vesopa_auth/public` (auth.vesopa.com), `vesopa_hosting/public` (cloud.vesopa.com), `vesopa_gift/public` (gift card shops) |

What the activity log records, and where to read it (back office >
Programming > Activity Log), is in [docs/activity-log.md](../docs/activity-log.md).

## APIs and connections

| Part | Connects to | Direction | Authentication | Where in the code |
|---|---|---|---|---|
| activity-log (Dart, in the apps) | `POST <apiBase>/activity/v1/events` on the back office (backoffice.vesopaepos.com, or loyalty.vesopa.com for the loyalty app), batches every 20 seconds | app to server | the app's own token (till/kitchen terminal token, loyalty member token) | `activity_log.dart` |
| activity-log (Dart) | a local file `activity-YYYY-MM-DD.jsonl`, kept 14 days | local | none | `activity_log.dart` |
| activity-log (Node) | a local file `<dir>/activity-YYYY-MM-DD.jsonl` (kept 30 days), and optionally the MySQL table `epos_activity_log` (kept 90 days) when the service passes a pool | local, database | the service's own database pool | `activity_log.js` |
| ai-client | DeepSeek, `https://api.deepseek.com`, model `deepseek-flash` | service to provider | key passed in by the service as `apiKey`; each service reads `DEEPSEEK_API_KEY` from its `.env` | `vesopa_ai.js` (`createClient`) |
| ai-client | Google Gemini (backup), `https://generativelanguage.googleapis.com/v1beta/openai`, model `gemini-3.5-flash-lite` | service to provider | `gemini.apiKey`; services read `GEMINI_API_KEY` (vesopa_hosting also falls back to `AI_TTS_API_KEY`) | `vesopa_ai.js` |
| ai-client | a usage log `<logDir>/ai-usage-YYYY-MM-DD.jsonl` (counts and cost, no prompt text) | local | none | `vesopa_ai.js` |
| cookie-notice | nothing remote. Stores the choice in a first-party cookie `vesopa_consent` on the parent domain and in localStorage `vesopa_cookie_consent` | browser only | none | `vesopa-cookies.js` |

Policy built into the AI client (owner-approved 2026-10-03): a call marked
`personal: true` is refused, because no customer personal data may go to
DeepSeek. Gemini is never used to get round the daily cap.

## Structure

```
shared/
  activity-log/
    activity_log.js        Node copy: file sink, optional database sink, redact() and scrubText()
    activity_log.dart      Dart copy for the Flutter apps: local file plus POST /activity/v1/events
    test/activity_log.test.js   redaction, file sink, and `sync-activity-log.sh --check` (drift)
  ai-client/
    vesopa_ai.js           createClient(), purposes and tiers, prices, peak hours, redact(), daily cap
    test/vesopa_ai.test.js tiers, cost, cap, and a drift check on the four copies
  cookie-notice/
    vesopa-cookies.js      the notice: auto-accept on first visit, small notice that hides itself, settings link
    vesopa-cookies.css     its style (loaded by the script from the same folder, for strict CSP sites)
    sync.sh                copies both files into the five websites
```

## Build, run, test

No build. From the repository root:

```bash
node --test shared/activity-log/test shared/ai-client/test
bash tool/sync-activity-log.sh            # copy activity_log.js / .dart into every app
bash tool/sync-activity-log.sh --check    # only report copies that differ
bash tool/sync-ai-client.sh               # copy vesopa_ai.js into the four services
bash shared/cookie-notice/sync.sh         # copy the cookie notice into the five sites
```

A change reaches users only when each consumer is released or deployed
(for example a till release, a back office deploy, or a website deploy).

## Status

- 2026-09-27: activity log for every Vesopa app and service (EPOS 1.9.1.0 era).
- 2026-10-03: one cookie notice for every Vesopa site; Vesopa AI client on DeepSeek.
- 2026-10-10: ai-client copied into the new pontardawerfc.com website.
- 2026-11-17: `advisor` purpose added for Vesopa AI in Vesopa Go.
- 2026-11-21: per-venue Vesopa AI removed from Go (#24); the `advisor` purpose now serves Vesopa AI on admin.vesopa.com.
- Checked 2026-12-08: every activity-log copy named by the sync script matches; the four ai-client copies match.

## What's left

- [ ] `LoughorRFC/website/src/vesopa_ai.js` has drifted from `ai-client/vesopa_ai.js` (only the `advisor` comment differs) and is not in `tool/sync-ai-client.sh` or the ai-client drift test. Add it to both and sync. Source: compared 2026-12-08. Waits on: code.
- [ ] `MetricMembership/app/lib/data/activity_log.dart` differs from `activity-log/activity_log.dart` and is not in `tool/sync-activity-log.sh`. Decide whether Metric's app should follow the shared copy. Source: compared 2026-12-08. Waits on: code.
- [ ] Vesopa AI on admin.vesopa.com, which uses ai-client's `advisor` purpose, is built but waits for the owner's go-ahead. Source: docs/OWNER-REQUESTS.md, 2026-11-21. Waits on: owner.

No other open task names this folder in docs/OWNER-REQUESTS.md or in the code
(no TODO or FIXME here).
