# Tasks, 8 Dec 2026: Vesopa EPOS promotions, debugged

Asked by the owner on 2026-12-08: debug the Vesopa EPOS till with The Vesopa
Kitchen's account (manager@vesopa.co.uk), look very closely at promotions, and
write down the bugs and the flow. Fixed on branch
`fix/epos-promotions-debug-2026-12-08`.

How it was checked: on the Pontardawe PC, the till built for Windows (debug),
with the Kitchen's real offers, deals and catalogue read from the live back
office (`/api/promotions/public`, `/till/deals`, `/till/products`). The bugs
were reproduced on the code as it was on main, then fixed. The live check
(`vesopa_epos/integration_test/promotions_live_test.dart`) signs in as the
Kitchen's manager, pulls through the till's own sync code, rings real items
into an in-memory database and checks what the till charges and sends. It
writes nothing to the venue.

## How promotions flow

1. **Back office > Promotions** (`vesopa_server/public/app.js`, `promoFields`)
   saves an offer to `epos_promotions`, and its products to
   `epos_promotion_products` (`vesopa_server/src/commerce.js`). Kinds:
   percent (value in tenths of a percent, 200 = 20%), amount (pence off each),
   fixed price, multi-buy ("3 for £10") and buy-x-get-y-free. Scope: named
   products, a department, a group, or the whole sale. Saving broadcasts
   `promotions` to the tills.
2. **Mix & match deals** are a separate page (Programming > Mix & match,
   `bo_mix_match`), fed to the till by `/till/deals` and kept in the till's
   database (`SyncService.pullDeals`).
3. **The till** reads `/api/promotions/public` (offers live today) in
   `CommerceRepository.loadPromotions`, refreshed when the back office
   broadcasts `promotions` (`commerceRefreshProvider`, main.dart).
4. **Pricing** happens in one place, `PricingEngine.price`
   (`vesopa_epos/lib/data/pricing_engine.dart`), in this order: goods, line
   offers, mix & match deals, the clerk's line discounts, whole-sale offers,
   manual discount, customer discount, voucher, points, gratuity. Callers:
   - the stored total (`OrderRepository.recalculate`): the Pay key, the
     open-bills strip, reports;
   - the sale screen's check (`sale_page.dart`, LiveReceipt);
   - the payment screen (`payment_page.dart`, `_totals`): what is charged;
   - the button badges (`PricingEngine.badgeFor`).
5. **The sale** goes to the back office from the outbox
   (`OrderRepository._enqueue`) into `epos_order_lines`, whose
   `discount_minor` and `promotion_name` feed the Promotions chart
   (`/analytics/promotions`), the discount report and reprinted receipts.

## The Kitchen's live offers (8 Dec)

| Offer | Kind | Applies to | When |
|---|---|---|---|
| Happy hour drinks (x3: ids 1, 5, 9) | 20% off | Drinks department (13 products) | 17:00-19:00 daily |
| Weekday lunch 10% (x3: ids 4, 8, 12) | 10% off | whole sale | always: no days or times set |
| 3 for £10 sides (x3) | multi-buy | no products named | never fires |
| Buy 2 get 1 free (x3) | buy 2 get 1 | no products named | never fires |

Mix & match: 2 Cocktails for £16, Any 2 Coffees for £5, 3 Sides for £10,
2 Teas for £2.50 (no products), 3 Pints for £10.

## Bugs found and fixed

| # | Bug | Seen on the Kitchen | Fix |
|---|---|---|---|
| 1 | **Department and group offers never came off.** Every pricing of a bill built its lines without department or group, so `Promotion.covers` never matched. The button still showed the badge, because `badgeFor` is given the department. | Coca-Cola's button showed "20% OFF"; 2 x Coca-Cola at 17:30 charged £5.00, £0.00 off | `OrderRepository.pricedLines` and `placesOf` give every line its department and group; the stored total, the sale screen, the payment screen and the upload all use it (`productPlacesProvider` in main.dart) |
| 2 | **The sale sent to the back office had no offer on its lines** (`discount_minor`, `promotion_id`, `promotion_name` never sent), so the back office Promotions chart and the discount report never showed an offer, and a reprinted receipt lost the offer lines | upload line keys: plu_id, is_modifier, name, quantity, unit_price_minor, tax_percentage, note, added_by, added_at | `_enqueue` prices the bill with the same engine and sends each line's offer |
| 3 | **Happy hour ran one minute too long**: the end time was included, so 17:00-19:00 was still on at 19:00-19:00:59 | "Happy hour drinks" active at 19:00: true | the end time is when it stops |
| 4 | **Overnight offers stopped at midnight** when the next day was not ticked: a Friday 22:00-02:00 late bar checked Saturday's tick at 01:00 | none at the Kitchen | the small hours belong to the day the window started |
| 5 | **An offer past its last day kept running on a till left on overnight**: the till only got "live today" from the server and never checked dates itself | none at the Kitchen | `starts_on`/`ends_on` read and checked on the till (date part only, so the time zone cannot move the day) |
| 6 | **A till that started offline had no offers at all** (kept in memory only) and charged full price through happy hour, while its deals, kept in the database, still worked | | the last list is saved on the till (shared preferences, per venue) and used when the back office cannot be reached |
| 7 | **Two stacking whole-sale percentages** were both taken from the same amount (10% + 10% of £100 = £20, should be £19) | | each is taken from what is left |
| 8 | **A whole-sale offer that does not stack was added to one that does** when it ranked lower | | after the first whole-sale offer, only stacking ones join |
| 9 | **One item could get an offer and a deal**: a product in a discounted department and a mix & match deal got both | not today (no overlap) | items a line offer has discounted are left out of mix & match |
| 10 | **Mix & match picked deals by price, not saving**: "2 for £11" (saves £1) could eat items "3 for £10" (saves £8) needed | | deals are tried in order of what they save on the basket |
| 11 | **Back office: a manager could change or delete another venue's promotion products** by id (PUT/DELETE `/api/promotions/:id` rewrote `epos_promotion_products` with no office check; PUT read the row back unscoped) | | both check the promotion is the venue's first; `vesopa_server/test/promotions-tenancy.test.js` |
| 12 | **Back office editor had no days or times**, though the till honours them: "Weekday lunch 10%" runs every day, all day | Weekday lunch 10% applies to every Kitchen sale | Promotions editor: Runs on Mon..Sun ticks, From and Until times; the list shows them |
| 13 | **The bill panels hid mix & match deals and item discounts**: both were in the TOTAL and on no row (sale screen and payment screen) | real till, signed on with a staff PIN: Subtotal £34.50, Offers -£2.85, TOTAL £25.65 (the £6.00 of deals shown nowhere) | Deals and Item discounts rows; after the fix the real till shows Deals -£6.00 and the rows add up |
| 14 | **The till's main screen threw while closing** (`shell.dart` dispose used `ref`), so a customer display on the same PC was never told the till had gone | every close of the real app | the pairing is kept from start-up |
| 15 | **Owner's decision: keep the price rung at.** A happy-hour drink rung at 18:50 and paid at 19:10 lost its offer | | item offers are judged at the time each item was rung (`addedAt`), whole-sale offers at the time the bill's first item was rung |

Live result after the fix (Windows, signed in as the Kitchen's manager, 8 Dec):
84 products, 12 offers read. 2 x Coca-Cola at 17:30: £5.00 down to £4.00.
Coca-Cola x2, Mojito, Espresso Martini, Chips x3 (gross £37.00): offers £4.00
(Happy hour drinks, Weekday lunch 10%), deals £6.00 (2 Cocktails for £16,
3 Sides for £10), total £27.00, and the stored total (the Pay key) agrees.
The upload's Coca-Cola line carries £1.00 off, "Happy hour drinks".

Tests: `vesopa_epos/test/promotions_till_test.dart` (12),
`vesopa_epos/integration_test/promotions_live_test.dart` (live, needs the
account as `--dart-define`), `vesopa_server/test/promotions-tenancy.test.js`.

## Real till on this PC (8 Dec)

`integration_test/promotions_app_test.dart` starts the real app (it commissioned
itself to the Kitchen from this PC's licence; the run signs in through the form
when it is not), signs a clerk on with a PIN (`--dart-define=EPOS_TEST_PIN`),
rings items on the Kitchen's own programmed keys and saves screenshots. With
Coca-Cola, Mojito, Espresso Martini and 3 Chips: Subtotal £34.50, Offers
-£2.85 (Weekday lunch 10%), Deals -£6.00, TOTAL £25.65, Pay £25.65.

## Left for the owner

- [x] **Duplicates removed 2026-12-09** (offers 5-12, as the Kitchen's manager).
- [ ] **Kitchen data, rest** (in the back office, as a user): each offer was
  there three times (seeded three times on 18 Jul); "3 for £10 sides" and "Buy
  2 get 1 free" name no products, so they never fire; "2 Teas for £2.50" deal
  has no products; set "Weekday lunch 10%" to Mon-Fri and lunch hours once the
  new editor is live.
- [x] **Decided 2026-12-08: keep both.** "Can combine" unticked only stops two
  whole-sale offers combining; an item offer and one whole-sale offer both
  apply, as before.
- [x] **Decided 2026-12-08: keep the price rung at.** Built (bug 15). A repeat
  tap merged into an earlier line keeps that line's ring time.
- [x] **Released 2026-12-08** (owner: merge, deploy, Pontardawe soft update):
  till 1.16.64 on admin.vesopa.com/downloads (unsigned, Store off);
  `src/commerce.js` live; Pontardawe tills asked on screen to update.
- [x] **`public/app.js` live 2026-12-09** with the Vesopa AI deploy (#7), the
  owner's choice. "Weekday lunch 10%" can now be given its days and hours in
  Promotions > Edit.
- [ ] **Vesopa Go does not apply promotions at all** (only mix & match:
  `vesopa_go/lib/data/mix_match_engine.dart`). The same Coca-Cola in happy hour
  is £2.00 on the till and £2.50 on Go. Owner's rule is that Go does
  everything, so Go needs the till's `PricingEngine` and offer feed; its copy
  of the mix & match engine also still picks deals by price (bug 10). Not done
  here: a Go release of its own.
- [ ] **Three till tests already fail on main** (not promotions, not changed
  here): `pricing_engine_test.dart` "redemption is rounded down to a whole
  step" (750, expected 700) and two in `update_prefs_test.dart` (the current
  version has no release notes). The rest of the suite (1,324) passes.
