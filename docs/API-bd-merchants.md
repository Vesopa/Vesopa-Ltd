# Bangladesh merchants: API contract for the back office

Written 2026-12-09 for the new back office (backoffice.vesopa.com), which
another session is building. This file lists the server APIs that its
Bangladesh screens should call. Everything here is in `vesopa_server` (live
back office server). None of it touches `public/app.js` or `public/index.html`.

## The flow, end to end

1. **Sign-up.** The merchant registers in one of two places:
   - in **Vesopa Go** (the register screen's country is set to Bangladesh), or
   - on the web: go.vesopa.com/bd/ → passport.vesopa.com/flow/?new=1&country=BD → auth.vesopa.com.
   Either way the venue is created with `country: 'BD'`, a district and an area (no postcode), currency BDT, timezone Asia/Dhaka, and a single 0% "No VAT" rate.
2. **Steps:** business → identity → payout → approval → PIN.
   - **Business:** type (proprietorship, partnership, private_limited, ngo), name, trade licence (optional while in testing), expected takings in poisha.
   - **Identity:** Stripe Identity on Vesopa's account. If Stripe will not check a Bangladeshi document, the status becomes `manual_review` and Vesopa's admin checks the ID at approval.
   - **Payout:** the bKash, Nagad or Rocket wallet, or the bank account, that Vesopa pays the takings into. It is stored AES-256-GCM encrypted. The app only ever sees a hint such as `bKash ••••5678`.
   - **Approval:** Vesopa's admin approves or rejects the venue. Until it is approved, QR payments are **practice** (no money moves).
   - **PIN:** the owner's manager PIN. Go then opens.
   - There is no Stripe Connect and no licence step. The licence is `test_free` while Go is in testing.
3. **Payments.** Each bill gets a QR code that opens a BosheBoshe hosted page (bKash, Nagad, Rocket, cards). The money lands in **Vesopa's one BosheBoshe account**. Every paid QR adds a row to the ledger. Vesopa pays each venue from the ledger in payout batches.

## Auth

Every `/api/admin/bd/*` route needs a back office JWT for a user with `role: 'admin'` (Vesopa staff, not venue managers). A JWT without that role gets 403.

## Venue region

| Call | Gives |
| --- | --- |
| `GET /api/tap/config` (device token) | `region: { country, currency, timezone, locale, district, area }` |

The region is stored in table `bo_venue_region`, keyed by venue email. A venue with no row is UK (GB, GBP, Europe/London, en-GB). Money is in minor units, which are **poisha** for BDT (৳1 = 100). Display taka with lakh grouping: `৳1,23,450.50`.

## A Bangladesh venue's own dashboard

A Bangladesh venue takes payment **only by QR through BosheBoshe**, which runs on SSLCommerz. It has no Stripe, no Tap to Pay, no card machine, no Teya and no Vesopa Reader.

**Vesopa Go** already shows this reduced dashboard:
- The Pay screen offers QR Pay only.
- Settings and Cards show "QR Pay with BosheBoshe", with Practice or Live.
- More has no Tap to Pay card.
- The Account checks steps are business, identity, payout, approval and PIN.

**The new back office** should do the same. On sign-in it calls:

| Call | Gives |
| --- | --- |
| `GET /api/venue/region` (any back office JWT; an admin can add `?office=`) | `{ office, country, currency, timezone, locale, district, area, payments }` |

For a Bangladesh venue, `payments` is `{ qr: 'bosheboshe', cards: false, tap_to_pay: false, card_machine: false, approval }`. For a UK venue it is `{ qr: 'dojo', cards: true, tap_to_pay: true, card_machine: true }`.

When `country` is `BD`, the back office should:
- hide the Stripe, Dojo, Teya, card reader and Tap to Pay settings;
- show taka (৳);
- show the venue's approval status, and that QR payments are practice until it is approved.

## Merchant approvals

Vesopa approves a venue only after its own **test payment** on it is verified (owner, 2026-12-10).

| Call | Body | Gives |
| --- | --- | --- |
| `GET /api/admin/bd/merchants?status=pending` | | `{ merchants: [...] }`. `status` is optional, one of `not_started`, `pending`, `approved`, `rejected` |
| `GET /api/admin/bd/merchants/:office` | | `{ merchant, payout_details, status, test_passed, test_payments, audit }`. `payout_details` is the decrypted account; show it only to admins |
| `POST /api/admin/bd/merchants/:office/test-payment` | `{ amount_minor }` (৳10 to ৳5,000) | 201, the QR payment as Go sees it, with `url` to pay it on. Live as soon as the server has BosheBoshe's key, even before approval. Its ledger line is `kind: 'test'` and is never paid out |
| `POST /api/admin/bd/merchants/:office/approve` | `{ note? }` | the venue's onboarding status. 409 until a live test payment is verified. QR payments go live and the venue gets an email |
| `POST /api/admin/bd/merchants/:office/reject` | `{ note }` (3+ characters, shown to the merchant) | the venue's onboarding status. The merchant gets an email |

`:office` is the venue's email.

Each item in `merchants` has these fields: `office`, `office_id`, `venue`, `legal_name`, `business_type`, `trade_licence`, `expected_monthly_minor`, `identity` (`not_started` / `processing` / `verified` / `requires_input` / `manual_review`), `payout: {method, hint} | null`, `approval`, `approval_note`, `approved_by`, `approved_at`, `owner_pin_set`, `created_at`.

A venue that changes its payout account after approval goes back to `pending`.

## Fees, checks and the ledger

**Fees are all-in:** Vesopa takes `BD_FEE_BPS` (default 200 = 2%) of each payment, or `BD_FEE_INTL_BPS` (default 300 = 3%) when the card was issued outside Bangladesh (`card_issuer_country_code` not `BD`) or the payment was not in BDT. The venue gets the rest; BosheBoshe's own charge comes out of Vesopa's fee.

**Every payment is checked by Vesopa's server.** `verified` = a signed IPN, `status=VALID`, the right amount, on Vesopa's own `tran_id`. `held` = settled by the signed return page only (until BosheBoshe's IPN arrives, which verifies it by itself), or a card with no issuer country. Held lines stay out of payouts until an admin verifies them. A wrong amount is not settled and raises an alert.

**Nothing is ever deleted.** There is no delete route, and MySQL triggers refuse a `DELETE` on `bo_bd_ledger` or a change to a line's money. A refund or correction is a new `adjustment` line.

| Call | Body | Gives |
| --- | --- | --- |
| `GET /api/admin/bd/ledger?office=&unpaid=1&held=1` | | `{ currency: 'BDT', entries }`, newest first, at most 1000 |
| `POST /api/admin/bd/ledger/:id/verify` | `{ note }` (how it was checked) | `{ entry }`. 409 unless the line is held |
| `POST /api/admin/bd/ledger/:id/refund` | `{ amount_minor, reason, reference }` (BosheBoshe's refund reference) | 201 `{ entry }`: a negative adjustment, the venue's share back in proportion, and a refund on the receipt (`epos_till_events`, staff "Vesopa"). Refund in BosheBoshe's panel first. Never more than was paid |
| `POST /api/admin/bd/ledger/:id/adjust` | `{ amount_minor (+/-), reason, reference? }` | 201 `{ entry }`: a correction to what the venue is owed |
| `GET /api/admin/bd/balances` | | `{ currency, balances: [{ office, venue, payments, gross_minor, gateway_fee_minor, vesopa_fee_minor, vesopa_margin_minor, owed_minor, held }] }`. Unpaid live sales and adjustments |
| `GET /api/admin/bd/alerts?open=1` | | `{ alerts: [{ id, office, qr_id, kind (held / amount_mismatch / payout_failed), detail, created_at, resolved_by, resolved_at }] }` |
| `POST /api/admin/bd/alerts/:id/resolve` | `{ note? }` | `{ ok }` |
| `GET /api/admin/bd/audit?office=` | | `{ audit: [{ office, actor, action, entry_id, note, created_at }] }`: every admin action, and every attempt by a venue that only Vesopa may make (`refused_*`) |

**Ledger line fields (`bo_bd_ledger`):**
- `office`, `qr_id` (unique, so a payment is never counted twice), `tran_id`
- `environment`: `live`, or `sandbox` for practice payments, which are never paid out
- `kind`: `sale`, `test` (Vesopa's own, never paid out) or `adjustment` (`ref_entry_id`, `reason`, `reference`, `created_by`)
- `gross_minor`, `vesopa_fee_minor`, `fee_bps`, `international`, `issuer_country`
- `gateway_fee_minor`: gross minus BosheBoshe's `store_amount`, kept as a record
- `net_minor`: what Vesopa owes the venue
- `verification` (`verified` / `held`), `verify_note`, `verified_by`, `verified_at`
- `method`, `source` (`ipn`, `return`, `practice` or `admin`), `payout_id`, `created_at`

## Payouts: every day at 23:00 UK time

The server batches each approved venue's verified, unpaid, live sales and adjustments at 23:00 Europe/London (GMT or BST; `BD_PAYOUT_AT`, `BD_PAYOUT_TZ`), once a day (`bo_bd_payout_runs`), and emails the summary to `SUPPORT_MAIL_TO`. A day whose refunds are larger than its takings carries over. Vesopa sends each payout and marks it paid.

| Call | Body | Gives |
| --- | --- | --- |
| `POST /api/admin/bd/payouts` | `{ office }` | 201 `{ payout, payout_details }`: a batch now. Approved venues only. 409 if nothing verified is owed |
| `GET /api/admin/bd/payouts?office=&status=` | | `{ currency, payouts }` |
| `GET /api/admin/bd/payouts/:id` | | `{ payout, payout_details }` |
| `GET /api/admin/bd/payout-runs` | | `{ runs, payout_at, time_zone }` |
| `POST /api/admin/bd/payouts/:id/paid` | `{ reference }` (bKash / bank transfer reference) | `{ payout }`. 409 unless the batch is `pending` |

**Payout fields (`bo_bd_payouts`):** `id`, `office`, `amount_minor`, `payments`, `method`, `payout_hint`, `status` (`pending` / `paid`), `reference`, `created_by`, `run_date`, `paid_by`, `paid_at`, `created_at`.

**The venue's own view:** `GET /api/venue/payouts` (back office session) gives `{ currency, fees, payout_at, entries, payouts }`, its QR payments (not Vesopa's tests) with the fee on each, and its payouts. Read only.

## Paid online is permanent (`src/bd_lock.js`)

At a Bangladesh venue the server answers 403 `{ error: "Paid online: only Vesopa can change this. Ask from the back office.", paid_online: true }` to:
- `POST /till/events` with `kind: 'refund'` on a sale paid by QR (a paid BosheBoshe payment with that `bill_ref`, or an uploaded payment with `entry_mode: 'online'`);
- `DELETE /till/open-bills/:id?reason=cancelled|merged` on such a bill;
- every card refund route (Tap to Pay, card machine, Stripe, Teya, Barclaycard, Vesopa Reader).

A cash sale's refund, and settling a bill, are unchanged. UK venues are never affected.

## The QR starter set (`src/venue_features.js`)

A Bangladesh venue has Sell, products and menu, QR Pay, sales and receipts, reports, staff and PINs, printers. Everything else is locked until it asks and Vesopa approves.

| Call | Body | Gives |
| --- | --- | --- |
| `GET /api/venue/features` (back office) / `GET /api/tap/features` (Go) | | `{ starter: 'qr', core, features: [{ key, label, summary, status (on / locked / requested / declined), views, go }], locked_views, locked_go }`; `{ starter: null, ... }` for a UK venue |
| `POST /api/venue/features/:key/request` / `POST /api/tap/features/:key/request` | `{ note? }` | 201, the features again. Emailed to `SUPPORT_MAIL_TO` |
| `GET /api/admin/bd/feature-requests?status=&office=` | | `{ requests }` |
| `POST /api/admin/bd/feature-requests/:id/approve` / `decline` | `{ note? }` | `{ request }`. Approving memberships or events also allows the module |

`GET /api/venue/region` and Go's `/api/tap/config` `region` carry the same `features`. A back-office user's call to a locked feature's API gets 403 `{ feature, requestable: true }`; devices are not gated, so a till's sync never breaks.

## QR payments (unchanged for Go)

Go keeps calling `/api/tap/qr*`. A Bangladesh venue's rows in `epos_qr_payments` carry these fields:
- `provider: 'bosheboshe'`
- `currency: 'BDT'`
- `gateway_url`
- `method`
- `environment`: `sandbox` until the venue is approved **and** the server has live BosheBoshe keys

**Payment pages:**
- `/pay/:code` shows the bill. `/pay/:code/go` goes to BosheBoshe.
- BosheBoshe posts its signed IPN to `POST /pay/bosheboshe/ipn`. It is HMAC-SHA256 checked, only `status=VALID` counts, and the amount must match.
- Practice payments use `/pay/:code/practice`.

## Server settings

The **Back office - patch** workflow, settings `bosheboshe`, writes the key to the server's `.env`: from the GitHub secrets `BOSHEBOSHE_API_KEY` and `BOSHEBOSHE_API_SECRET` when they are set, otherwise copied on the server from cloud.vesopa.com's own BosheBoshe settings (`SSLCZ_API_KEY`, `SSLCZ_API_SECRET`, `SSLCZ_BASE_URL`; only read). Either way it also sets `BOSHEBOSHE_MODE=live`.

Without the key, everything runs in mock/practice mode.

Optional settings:
- `BOSHEBOSHE_BASE_URL`: default `https://bosheboshe.com`
- `BD_FEE_BPS` (default 200) and `BD_FEE_INTL_BPS` (default 300)
- `BD_PAYOUT_AT` (default `23:00`) and `BD_PAYOUT_TZ` (default `Europe/London`)
- `SUPPORT_MAIL_TO`: where the daily payout summary and feature requests go
