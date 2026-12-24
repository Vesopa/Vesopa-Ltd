# Xero app partner certification: Vesopa EPOS

Checked against Xero's *Certification checkpoints*
(developer.xero.com/documentation/xero-app-store/app-partner-guides/certification-checkpoints,
read 2026-12-15) and the pricing page. Code: `vesopa_server/src/xero*.js`,
`vesopa_server/public/xero.js`, till `vesopa_epos/lib/data/xero_api.dart`.

## How certification works

| Plan | Connections | Monthly fee (AUD) | Certification |
| --- | --- | --- | --- |
| Starter (now) | 5 | none | no |
| Core | 50 | 35 | no |
| **Plus** | 1,000 | 245 | **required** (App Store listing optional) |
| Advanced | 10,000 | 1,445 | required + security assessment (yearly) |

1. Build and test against a Xero **Demo Company** (Starter plan is enough).
2. Developer portal > Vesopa EPOS > **Manage Plan**: move to Plus. That starts
   Xero's certification review against the checkpoints below (a card is
   needed to leave Starter).
3. Once certified: optionally create the App Store listing (portal > App
   listing; needs Plus).

## The checkpoints

| # | Checkpoint | Where Vesopa meets it | Status |
| --- | --- | --- | --- |
| 1 | Setup page, connect/disconnect | Back office > Commerce > Accounting (Xero) (`/accounting`, `/v2/accounting`): shows the connected organisation and the connection status, Connect to Xero when not connected, Disconnect | done |
| 1 | Disconnect with DELETE /connections | `disconnect()` in src/xero.js calls `DELETE /connections/{id}`, then forgets the tokens | done |
| 1 | Handle a disconnect from Xero's side | a 401/403 (or a refused refresh) marks the connection `expired`; the page and the till say "no longer connected ... connect again" | done |
| 1 | One or several organisations | several allowed in one sign-in: the venue chooses one, Vesopa disconnects from the others | done |
| 1 | Off-boarding | Disconnect on the page; **to do**: disconnect automatically when a venue's licence ends or it is closed (needs the owner's rule for when) | open |
| 1 | No Xero logins asked for; no pop-ups; no tokens or secrets in the browser | Xero's own sign-in in the same tab (no pop-up); tokens sealed on the server (AES-256-GCM), never sent to a browser or till | done |
| 2 | App name | "Vesopa EPOS": no "Xero" in it | done |
| 2 | Xero's connect/disconnect buttons "where possible" | plain Vesopa buttons without the Xero logo (allowed by Xero's branding page). Xero's own button images can be used instead once downloaded from developer.xero.com (Xero-Connect-Buttons.zip) | optional |
| 3 | App Launcher | **owner**: portal > Configuration > *Login URL for App Launcher* = `https://backoffice.vesopaepos.com/accounting` | owner |
| 4 | Minimal scopes, offline_access | `offline_access accounting.invoices accounting.payments accounting.contacts accounting.settings.read` (granular scopes, as required for apps created after 2026-03-02); each one's use is written beside SCOPES in src/xero_client.js | done |
| 5 | Error handling | every day has a status and Xero's own error message (Days table, till's Xero key); the connection's last problem is shown on the page | done |
| 6 | Data integrity | ACTIVE accounts only, never Xero's system accounts; never an archived contact (made active again); the invoice is in the venue's currency and the page warns when the organisation's base currency differs | done |
| 7 | Account and payment mapping, no default assumed | every account, tender account and tax rate is chosen by the venue; nothing pre-selected (a "Usually: ..." hint only); nothing is sent until the sales account, the tenders and the outside-VAT rate are chosen | done |
| 8 | Taxes | each VAT rate the tills use is mapped to a Xero tax rate; tax amounts are not posted (Xero works them out) | done |

## The owner's part before applying

- **App type.** The app was created as *Mobile or desktop (PKCE)*. The server
  works with it, and also with a *Web app* (client secret, kept only on the
  server: set `XERO_CLIENT_SECRET`). A Web app is the usual type for a
  server-side integration like this one; Xero's pages do not say whether a
  PKCE app can be certified, so ask Xero (developer support form) or create a
  Web app "Vesopa EPOS" with the same redirect URI.
- **Webhooks.** Delivery URL `https://backoffice.vesopaepos.com/webhooks/xero`
  (the route is on the back office). "Intent to receive" passes once the server
  is deployed with `XERO_WEBHOOK_KEY`.
- **App Launcher** URL (checkpoint 3).
- **Privacy policy and terms URLs** on the app details page (optional fields,
  expected by reviewers).
- A short demo for the reviewer: connect a Demo Company, map, send a day,
  resend, disconnect.
