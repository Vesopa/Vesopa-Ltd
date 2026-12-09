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

| Call | Body | Gives |
| --- | --- | --- |
| `GET /api/admin/bd/merchants?status=pending` | | `{ merchants: [...] }`. `status` is optional, one of `not_started`, `pending`, `approved`, `rejected` |
| `GET /api/admin/bd/merchants/:office` | | `{ merchant, payout_details, status }`. `payout_details` is the decrypted account; show it only to admins |
| `POST /api/admin/bd/merchants/:office/approve` | `{ note? }` | the venue's onboarding status. QR payments go live and the venue gets an email |
| `POST /api/admin/bd/merchants/:office/reject` | `{ note }` (3+ characters, shown to the merchant) | the venue's onboarding status. The merchant gets an email |

`:office` is the venue's email.

Each item in `merchants` has these fields: `office`, `office_id`, `venue`, `legal_name`, `business_type`, `trade_licence`, `expected_monthly_minor`, `identity` (`not_started` / `processing` / `verified` / `requires_input` / `manual_review`), `payout: {method, hint} | null`, `approval`, `approval_note`, `approved_by`, `approved_at`, `owner_pin_set`, `created_at`.

A venue that changes its payout account after approval goes back to `pending`.

## Ledger and payouts

| Call | Body | Gives |
| --- | --- | --- |
| `GET /api/admin/bd/ledger?office=&unpaid=1` | | `{ currency: 'BDT', entries }`, newest first, at most 1000 |
| `GET /api/admin/bd/balances` | | `{ currency, balances: [{ office, venue, payments, gross_minor, gateway_fee_minor, vesopa_fee_minor, owed_minor }] }`. Unpaid live entries only |
| `POST /api/admin/bd/payouts` | `{ office }` | 201 `{ payout, payout_details }`. Takes every unpaid live entry for the venue into one batch. Approved venues only. 409 if nothing is owed |
| `GET /api/admin/bd/payouts?office=` | | `{ currency, payouts }` |
| `POST /api/admin/bd/payouts/:id/paid` | `{ reference }` (bKash / bank transfer reference) | `{ payout }`. 409 unless the batch is `pending` |

**Ledger entry fields (`bo_bd_ledger`):**
- `office`, `qr_id` (unique, so a payment is never counted twice), `tran_id`
- `environment`: `live`, or `sandbox` for practice payments, which are never paid out
- `gross_minor`
- `gateway_fee_minor`: gross minus BosheBoshe's `store_amount`
- `vesopa_fee_minor`: env `BD_VESOPA_FEE_BPS`, default 0
- `net_minor`: what Vesopa owes the venue
- `method`, `source` (`ipn`, `return` or `practice`), `payout_id`, `created_at`

**Payout fields (`bo_bd_payouts`):** `id`, `office`, `amount_minor`, `payments`, `method`, `payout_hint`, `status` (`pending` / `paid`), `reference`, `created_by`, `paid_by`, `paid_at`, `created_at`.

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

The **Back office - patch** workflow, settings `bosheboshe`, writes three values to the server's `.env`:
- `BOSHEBOSHE_API_KEY` and `BOSHEBOSHE_API_SECRET`, both from GitHub secrets
- `BOSHEBOSHE_MODE=live`

Without the keys, everything runs in mock/practice mode.

Optional settings:
- `BOSHEBOSHE_BASE_URL`: default `https://bosheboshe.com`
- `BD_VESOPA_FEE_BPS`
