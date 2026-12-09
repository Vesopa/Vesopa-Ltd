# Vesopa Tap (superseded by Vesopa Go)

Vesopa Tap was the handheld app for Vesopa EPOS: clerks took orders at the
table and card payments on the phone itself (Dojo Tap to Pay). It was built
for Android and iPhone as `com.vesopa.tap`, version 1.0.0+1, between
2026-10-25 and 2026-10-27. It was never published to a store.

**It is superseded.** On 2026-10-27 (commit af015d34) Vesopa Tap and Vesopa
EPOS Lite were merged into **Vesopa Go** (`com.vesopa.go`), in
[../vesopa_go/](../vesopa_go/). All of Tap's code, tests and docs moved there.
Work on Go, not here.

## What is still in this folder

No source code. Git tracks nothing here except this README. What is on disk
is left over from local builds on the old PC and can be deleted:

- empty folders: `lib/` (`config`, `data`, `nfc`, `payments`, `ui/pages`),
  `test/`, `docs/`, and the `android/` and `ios/` project skeletons;
- generated files: `.flutter-plugins-dependencies`, `vesopa_tap.iml`,
  `.idea/`, `android/.gradle/`, `android/local.properties`,
  `android/replay_pid*.log` (Gradle crash logs),
  `ios/Flutter/ephemeral/`.

The last full source is in git at the commit before the merge:
`git show af015d34^:vesopa_tap/README.md`, or
`git ls-tree -r af015d34^ -- vesopa_tap`.

## How it fitted with the other Vesopa apps

A Tap phone was a terminal like a till: signed in with Continue with Vesopa
through `/api/terminal/vesopa/commission`, holding a till token and a till
seat, and reading the till's own endpoints. Its server half lives on in the
back office and is used by Vesopa Go today:

- `vesopa_server/src/tap.js` (`/api/tap/*`), `schema/schema_tap.sql`,
  `test/tap.test.js`;
- the back office page first called **Vesopa Tap** (now the Vesopa Go page).

## APIs and connections

Tap no longer runs anywhere. The routes it called are the ones Vesopa Go
calls now, under the same names (see
[../vesopa_go/README.md](../vesopa_go/README.md#apis-and-connections)):

| Purpose | Endpoints (back office) |
| --- | --- |
| Sign-in and commissioning | `/api/terminal/vesopa/commission`, Vesopa Auth (auth.vesopa.com, PKCE, the `vesopa-epos` client; Tap never got its own) |
| Menu, staff, floor | `/till/products`, `/api/till/modifiers`, `/api/till/screens`, `/till/staff`, `/till/floor` |
| Tables, kitchen, sales | `/till/open-bills`, `/till/kitchen/tickets`, `/till/kitchen/board`, `/till/orders` |
| Settings | `/api/tap/config`, `/api/tap/settings` |
| Payments | `/api/tap/payments` (Dojo, key on the server), `/api/tap/payments/:id/refund`, `/api/tap/receipts` |
| Members, vouchers | `/api/loyalty/card`, `/api/vouchers/validate` |
| New venue | `/api/tap/register` |

Third parties: Dojo Tap to Pay on iPhone SDK 0.0.11 on the phone, Dojo's API
through the server. Both were later dropped from Go (2026-11-18); Go uses
Stripe Terminal for Tap to Pay.

## Structure (as it was, at af015d34^)

```
vesopa_tap/
  pubspec.yaml               vesopa_tap 1.0.0+1
  lib/
    config/constants.dart    where it talks to (--dart-define)
    data/
      models.dart            venue, clerk, menu, table, bill, tender (whole pence)
      bill_math.dart         splits and tips, exact to the penny
      api.dart               the back office: commission, /till/* (staff, products, floor, open bills,
                             kitchen), members, vouchers, /api/tap/* (payments, refunds, receipts)
      venue_data.dart        the venue's products, modifiers, screens and floor as Tap's menu and tables
      payloads.dart          a bill as the till's open bill, kitchen ticket and sale
      outbox.dart            sales and tickets kept on the phone until the server takes them
      vesopa_sso.dart        Continue with Vesopa (PKCE, system browser)
      clerk_auth.dart        PIN, staff card, Face ID / fingerprint
      session.dart           phases, live bills with the tills, kitchen, voids, tenders (Riverpod)
      demo_venue.dart        "Try the demo"
    nfc/staff_card.dart      staff cards and fobs by NFC
    payments/payment_service.dart   Dojo Tap to Pay (and the demo's pretend payments)
    ui/                      theme, welcome + register, setup, PIN lock, tables, order (hold/fire, voids),
                             bill (member, voucher, splits), pay (tap, card machine, cash, receipt), quick sale,
                             more (refunds, staff cards)
  ios/Runner/DojoTapToPay.swift    Dojo's Tap to Pay on iPhone SDK, over com.vesopa.tap/dojo
  android/.../MainActivity.kt      the same channel (Android SDK to come)
  test/                      api_paths, bill_math, demo_flow, discount, session, venue_sync (26 tests)
  docs/BRIEF.md, docs/PLAN.md      now in vesopa_go/docs/
```

Every one of these files has a successor in `vesopa_go/lib` with the same
name (for example `vesopa_go/lib/data/bill_math.dart`).

## Build, run, test and release

Nothing to build: there is no `pubspec.yaml` here. It never had a release
workflow; Go's are `go-android.yml` and `go-ios.yml`. To look at the old app,
check it out from git into a scratch folder:

```bash
git worktree add ../tap-old af015d34^
cd ../tap-old/vesopa_tap
flutter test           # 26 tests then
flutter run            # "Try the demo": PINs 1111, 2222, 3333
```

## Status

- 2026-10-25: Tap 1.0 phase 1 (d3a1855f); phases 2 to 4 the same evening
  (server e6fd4452 / 863a69c6): back-office switch, tables, kitchen, voids,
  outbox, card machine, refunds, receipts, members, vouchers.
- 2026-10-27: merged into Vesopa Go (af015d34); `vesopa_tap/` source removed.
- Never on the App Store or Google Play. `com.vesopa.tap` is still checked
  for by the read-only `go-recon.yml` workflow.

## What's left

Nothing is left for Tap itself. Tap's own open items (from its
`docs/PLAN.md`, 2026-10-25) were carried into Go and are tracked there:

- [x] Deploy the server half live: done with Go (`go-server live`, 2026-10-27).
- [x] Android build in GitHub Actions: done for Go (`go-android.yml`, `go-build-check.yml`).
- [x] Gift cards: in Go (`/api/gift-cards/*`).
- [x] Own Vesopa Auth client: Go has `vesopa-go` (Tap used `vesopa-epos`).
- [x] Store listing: done for Go.
- [ ] Tap to Pay on iPhone in store builds: now Go's task (Stripe, Apple distribution entitlement). See [../vesopa_go/README.md](../vesopa_go/README.md#whats-left). (OWNER-REQUESTS.md, 2026-11-26; owner, Apple)
- [ ] Optional clean-up: delete this folder's leftover build files, or the whole folder once nobody needs the pointer. (2026-12-08; owner)
