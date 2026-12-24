# Teya certification: Windows till (POSLink, Teya SDK, pairing)

Started 2026-12-11. EPOS 1.16.67. Sandbox only (partner.teya.xyz). Test venue: The Vesopa Kitchen.

## Certified (2026-12-16)

Teya's Certificate of Integration for **Vesopa Software**: type **POSLink SDK**, flows tested
**Sale, Refund, Void**, certified 16 December 2026, renewal **16 December 2027**. Online payments
were not part of it, so live Teya online checkout stays closed until Teya issues Vesopa's
production plugin type (`TEYA_LIVE_PLUGIN_TYPE`); the menu keeps Dojo.

Live apps (production, issued 2026-12-17), kept in the gitignored `.env.teya` and installed on the
back office `.env` with `tool/install_teya_env.py` (never in this repository):

| App on Teya | Server setting | Used for |
|---|---|---|
| ePosLink Production API | `TEYA_LIVE_PAIRING_CLIENT_ID/SECRET` | the till's Teya SDK pairing code |
| Device Code API | `TEYA_LIVE_DEVICE_CLIENT_ID/SECRET` | "Use a QR code" sign-in, token refresh |
| Web app "VesopaBackoffice" | `TEYA_LIVE_WEB_CLIENT_ID/SECRET` | "Sign in with Teya" in Card Payments |

The web app's addresses as registered with Teya: redirect `https://backoffice.vesopaepos.com/auth/teya`
(Teya's return, code swapped with PKCE in `src/teya.js` `finishWebSignIn`), post-logout
`/v2/card-payments?teya`, back-channel logout `POST /v2/card-payments?teya_backchannel` (answered
200; Vesopa holds no browser session with Teya, so it ends nothing and is not trusted to disconnect
a venue). A venue switches to Live in Card Payments, Teya; The Vesopa Kitchen was the first
(2026-12-17).

Teya's test list is at https://docs.teya.xyz/poslink/test. It is written for the POSLink **API**:
pairing with an `Idempotency-Key`, the pairing event stream, `client_credentials` tokens.
Vesopa's Windows till uses Teya's **SDK app** (TeyaEposIntegrationsApp.exe 1.10.0, JSON-RPC over
stdin/stdout), as Teya require wherever an SDK exists. The SDK app does the pairing, the event
stream and the tokens itself. The table below says, for each case, what the tester does and what
Vesopa shows. Ask Teya (partnersupport@teya.com) to confirm the API-only cases count as covered by
the SDK.

How the till uses the SDK: `vesopa_epos/lib/payments/teya_sdk.dart` (process, JSON-RPC, signature
check), `teya_sdk_provider.dart` (payments), `teya_receipt.dart` (receipts on the card machine),
`ui/settings_page.dart` (Card payments, Dojo | Teya tabs, Teya pairing panel),
`ui/teya_pair_prompt.dart` (first-time prompt). Server: `vesopa_server/src/teya.js`
(`/till/teya/config`, `/till/teya/sdk-link`, `/teya/tills/:id/pair|unpair`, `/till/card-provider`).

## Before testing

1. Back office /v2/ › Payments › Card Payments › Teya: Use Teya, Sandbox, Tills' card machines = Teya, Save.
   (Or set just the test till: Devices › Terminals, card provider Teya; or the till's own
   Settings › Card payments › Teya tab › Use Teya.)
2. A card machine (or Teya's mock payment app on an Android phone) signed in to the sandbox store.
3. The till downloads Teya's app once (about 75 MB) and checks Teya's signature
   (thumbprint E6AB81F92407D2747FE621FD58A5DAF0F904330B, CN=epos.teya.com).

## Setup flow: pairing (mandatory)

| # | Case | What to do | What Vesopa shows | Status |
|--|--|--|--|--|
| H1 | Start pairing | Till: Settings › Card payments › Teya › **Pair card machine** (or the first-time prompt, or back office **Pair on till**) | Teya's window shows the six-digit code; the till and back office show the steps ("Menu → POS integrations → turn on Integrated mode → Enter pairing code"); back office shows "Code showing on the till" | to test |
| H2 | Enter code on card machine | Enter the code on the machine | Machine: "Successfully authorised". Till: "Paired: <machine> · <serial>"; back office row turns **Paired** with machine, serial and store. Teya's tokens stay inside the SDK app on the till; the server keeps only names and ids (`epos_teya_sdk_links`), never a secret | to test |
| H3 | Store access token | Take a payment | The SDK app gets and refreshes tokens itself; the till sends the payment to the paired machine with no store or machine list | to test |
| H4 | Integrated mode | Machine: Menu › POS integrations › Integrated mode on | Payment requests are picked up automatically | to test |
| U1 | Code expires | Leave the code until it expires | Teya's window shows a new code (SDK). If the window is closed, setup answers CANCELED and the till says "Pairing was cancelled..."; press Pair card machine again for a new code | to test |
| U2 | Connection drops while waiting | Unplug the network while the code shows, plug back, enter the code | The SDK app reopens its stream; setup still answers SUCCESS | to test |
| U3 | Credentials lost after delivery | Till: **Pair again** (clearDeviceLink) | The till forgets the machine, reports "unpaired" to the back office, and setup shows a new code | to test |
| U4 | Wrong code (optional) | Enter a wrong code | Machine says invalid; the till keeps waiting | to test |
| U5 | Store token expires | Leave the till idle past the token life, then pay | The SDK app refreshes in the background; payment succeeds | to test |

## Payment flow (mandatory)

| # | Case | What to do | What Vesopa shows | Status |
|--|--|--|--|--|
| P1 | Send payment request | Ring up a sale, Card | `makePaymentAndSubscribe` (amount in pence, currency GBP, `useTeyaDefaultUi:false`); the till's payment screen blocks a second payment until this one is final | to test |
| P2 | Present card | Tap/insert card | Progress on the till ("Present card", "Enter PIN", ...) from `inProgressState`; on SUCCESSFUL the sale closes and the till can take the next one | to test |
| P3 | Token expires during payment | As Teya describe (send with ~1 minute left, wait) | Handled inside the SDK app; payment succeeds | to test |
| P4 | Machine does not receive the request | Turn the machine off, take a card payment | After 45 s with no pick-up the till says "The card machine has not picked up the payment. Check it is on, online and in Integrated mode, or cancel."; Cancel sends `cancelPayment`. A lost connection asks `subscribeToPayment` for the outcome before reporting it as unknown ("check the card machine's screen") | to test |

## Cancellation (mandatory: on the card machine)

| # | Case | What to do | What Vesopa shows | Status |
|--|--|--|--|--|
| C1 | Cancel from the till (optional) | Cancel on the till's payment screen | `cancelPayment`; "Cancelling on the card machine…", then "Cancelled from the till." | to test |
| C2 | Cancel on the card machine | Press Cancel on the machine | "Cancelled on the card machine." No money taken; the bill stays open | to test |

## Refunds (optional; then both mandatory)

| # | Case | What to do | What Vesopa shows | Status |
|--|--|--|--|--|
| R1 | Refund | Receipts › refund a Teya card sale | `refundPayment` with the Teya payment id; success or the reason | to test |
| R2 | Refund receipt | Print the refund | Thermal receipt with "Card payment with Teya" and the outcome; on a till with no printer, on the card machine | check |

## Tips (optional; then both mandatory)

| # | Case | What to do | What Vesopa shows | Status |
|--|--|--|--|--|
| T1 | Tip via ePOS | not built yet: the till sends `tip: 0` | - | open |
| T2 | Tip via card machine | Tipping on in the machine, pay with no tip | Machine asks for a tip; the till records it as gratuity (`tip` from Teya) and prints it | to test |

Owner's choice 2026-12-14: **no tips in this certification.** Teya: if tips are claimed, T1 and T2 are both mandatory, and T1 is not built. Adding tips later needs a new certification.

## Receipts

- Thermal receipt (till printer): the venue's own receipt as now, plus under the card payment:
  "Card payment with Teya", card brand and last four, auth code, Teya reference, and Teya's own
  receipt text (`metadata.receiptText`) verbatim; at the bottom "Powered by Vesopa EPOS".
  Only receipts with a Teya payment change.
- Card machine printer (`printCustomTemplate`): used when the till has no receipt printer and
  automatic receipts are on, and by the **Test receipt** button. Venue logo (under 200 KB),
  name, address, phone, VAT and company numbers, items, subtotal, VAT, tip, total, card details,
  Teya's text, the venue's footer, "Powered by Vesopa EPOS", "Vesopa EPOS Ltd · vesopaepos.com".
  Within Teya's limits: at most 150 rows (items cut at 90 with "+ n more items") and under 250 KB.

## Evidence to collect for Teya

For each case: a photo of the till screen and the card machine, the till's Teya logs
(Settings › Teya › Teya logs, which zips the SDK app's logs) and the row in back office
Card Payments › Teya.

## How Teya certify an SDK integration (docs.teya.com/poslink/get-certified, read 2026-12-14)

No meeting: email partnersupport@teya.com a **screen recording** of every flow claimed (Setup, Payment,
Cancellation, Refund) and **Step 1 of the Integration Summary**. Teya review it and unlock production.
Each platform is certified on its own, so Windows goes first and Android/iOS later on their SDKs.
Our filled summary (Windows SDK only, no Direct API, no tips) is kept outside the public repo.

Card machine receipt fix (2026-12-14): `teya_receipt.dart` sent `type` keys and wrapped table cells in
`element`; Teya's printCustomTemplate reads `rowType`, `elementType`, and plain Text cells
(`text`, `bold`, `align`). Fixed, with a shape test in `test/teya_pairing_test.dart`. Needs a till build
before the Test receipt button can show it on a card machine.

Slow payments fix (2026-12-14, till 1.16.69): Teya's SDK app answers makePaymentAndSubscribe,
subscribeToPayment and printCustom* again and again under the request's own id (NEW, IN_PROGRESS ...,
SUCCESSFUL). The till only passed on the first answer, so an approved payment sat on the till until
somebody cancelled and the till asked Teya again (log: SUCCESSFUL at 21:34:48, till's cancel at 21:35:52).
`TeyaSdk._onLine` now passes every later answer to `notifications`; test `test/teya_sdk_lines_test.dart`.
Second cause, found on the £5.00 sale (till 1.16.70): Teya's Java app writes "£" and "·" (in
`metadata.receiptText`) in the Windows code page, and `utf8.decoder` dropped that whole SUCCESSFUL line.
The till now reads Teya's output line by line from the bytes (UTF-8, else Windows-1252: `teyaLines`) and
sends its own requests as ASCII-only JSON (`asciiJson`), so "£" in a receipt cannot be misread either.
Teya's signature check (PowerShell, 10 s to minutes on a busy till or with a slow Google Drive G: drive)
is remembered by the file's SHA-256 in `teya_sdk/verified.json`, so it runs once per SDK version.

## Not done yet

- Tip via ePOS (T1).
- Card diagnostics page has no Teya section; use Teya logs.
- Live: needs Teya's production pairing app (`TEYA_LIVE_PAIRING_CLIENT_ID/SECRET` in the
  server .env) after certification.
