# Vesopa Drop

**Order It. Get It. Enjoy It.** Vesopa's multi-restaurant ordering and
delivery app (iPhone, iPad, Android). Restaurants on Vesopa EPOS take orders
through it; the pilot is Scrum V Café & Bistro at Pontardawe RFC.

A separate app from Scrum V Express (`scrumv_express/`), which is untouched:
its own app ID `com.vesopa.drop`, its own code and its own workflow.

## Decided with the owner (2026-12-20)

- A completely new app; Scrum V Express keeps its own App Store launch.
- Look: black and white with **Vesopa Lime** `#A5C715`, the green of the
  real Vesopa logo. Approved from the design previews.
- **Drivers:** each restaurant's own (as Scrum V today). A shared Vesopa
  driver team may come later.
- **Payments:** straight to each restaurant through its own Dojo or Teya;
  Vesopa invoices its commission monthly.
- Orders stay ordinary **Vesopa online orders**, so they reach the venue's
  tills and kitchen screens with no new system.

## What works now (first build)

- Home, from the live Vesopa menus: the restaurants, their real dishes,
  prices, opening hours, delivery and collection times, closed state.
- Search across restaurants and dishes, menu-section chips, delivery or
  collection switch, pull to refresh, plain-English errors with Try again.
- Large text: cards grow with the phone's text size (tested at 160% on a
  320 × 640 phone).
- The Vesopa "V" drawn from the official `logo.svg` shapes.

- **Restaurant menu** (2026-12-20): photo, open or closed, delivery and
  collection times, open-until, section tabs that jump, every dish with its
  description, price, photo, sold-out state and how many are in the basket.
- **Dish sheet**: the restaurant's own extras with their rules (choose 1,
  optional up to N, required groups refuse "Add" until chosen), priced extras
  added to the price, a note for the kitchen, quantity. Allergens: what the
  tills list; an empty list is never shown as "no allergens", the person is
  asked to check with the restaurant.
- **Basket**: one restaurant at a time (adding from another asks first),
  same dish cooked the same way merges, quantities, empty, delivery or
  collection, subtotal; sold-out dishes are taken out on refresh and named.
  Lines are sent in the shape Vesopa online ordering already prices
  (`item_id`, `qty`, `add_ons`, `note`).
- **App icon**: the owner's scooter logo (`tool/make_icons.py`).

- **Checkout as a guest** (owner, 2026-12-20: "Guest or account"): name and
  phone; for delivery the address, with the postcode checked against the
  restaurant's delivery area as it is typed; the restaurant's own fee,
  free-over amount and minimum; a delivery paid by card (the restaurant's own
  Dojo or Teya payment page) or in cash to the driver, as the restaurant
  allows, a collection when it is collected; a note; "Remember my details on
  this phone". Orders go through the existing Vesopa online-order routes
  (`/delivery/order`, `/order`), so they reach the tills and kitchen screens;
  one Idempotency-Key per attempt, kept across retries, so an order is never
  placed twice. The server prices the order.
- **Live order page**: the restaurant's own progress (sent, accepted,
  ready, on the way with the driver's first name, delivered or collected),
  checked every 10 seconds; the scooter rides while it is out; Pay for a
  card order not yet paid; cash due to the driver. **Orders** tab: the
  orders placed on this phone.

Not yet (each says so in the app, nothing pretends to work): favourites,
reorder, ratings, a live driver map, the restaurant and driver screens, admin.

## Window sizes (iPad, Split View, tablets)

The layout follows the app's **window**, never the device: an iPad in Slide
Over is as narrow as a phone. `lib/ui/adaptive.dart` has the sizes.

| Window | Width | Layout |
|---|---|---|
| compact | under 600 | The phone design, with the floating tab bar |
| medium | 600 to 999 | The side rail (`lib/ui/rail.dart`), pages in columns |
| expanded | 1000 and up | The rail and a second pane: the basket beside the menu, an order beside the list |

- A window can change size at any moment, and nothing may be lost: the tab,
  the scroll position, typed text, chosen extras, an open dish. So keep the
  same widgets in the same place across layouts, and never key a page by size.
- iPad: all four orientations, one window (`ios/Runner/Info.plist`). iPhone:
  upright only.
- From iPadOS 26 a window has its own close and minimise buttons at the top
  left. `ios/Runner/SceneDelegate.swift` keeps the pages below them.
- Tests: `test/shell_test.dart`, `test/window_sizes_test.dart` and
  `test/*_wide_test.dart`. By hand: an iPad with the app in Split View,
  dragging the divider while a dish is open, and in a small window, where Back
  and Close must be clear of the window's own buttons.

## Order notifications

A device follows an **order**, not an account, so guests get them too. The
app never asks at launch: only from an order's page or the Account tab. Only
that order's progress is ever sent, never adverts.

| Part | Files |
|---|---|
| App | `lib/data/push.dart`; the offer in `lib/ui/order_page.dart`, the switch in `lib/ui/account_tab.dart` |
| iPhone and iPad | `ios/Runner/PushBridge.swift`, `LiveActivities.swift`; the live card in `ios/DropLive/`, shared with the app through `ios/Shared/` |
| Android | `android/app/src/main/kotlin/`: `PushBridge.kt`, `OrderMessages.kt` (what Firebase brings), `OrderNotification.kt` (one notification an order, with a progress bar, moved along in place) |
| Server | `vesopa_server/src/drop_push.js` (routes and the 5-second look at followed orders), `drop_push_send.js` (Apple and Google), `schema/schema_drop_push.sql` |

- The stages and their words are the same in `TrackedOrder`
  (`lib/data/orders.dart`) and in `drop_push.js`: change them together.
- What is kept, and for how long, is promised on the privacy page
  (`vesopasoftware/site/apps/vesopa-drop.html`) and in the store answers
  (`store/README.md`): change those too if it changes.
- The live card's own link (`vesopadrop://order/<id>`) opens only an order that
  has a card on that device: any app or web page can open such a link.
- Tests: `flutter test test/push_test.dart`; in `android`, after a build,
  `./gradlew :app:testDebugUnitTest` (Java 21); `ios/RunnerTests` in Xcode; in
  `vesopa_server`, `node test/drop-push.test.js` (a local MariaDB, with
  `DINEIN_TEST_USER` and `DINEIN_TEST_PASS`, else it skips; it has an Apple and
  a Google of its own, so nothing is sent). CI runs all four.
- By hand, on a real phone with a signed build (TestFlight or Play internal
  testing) and the server part in place: place an order, tap Turn on, lock the
  phone, then accept the order on a till. The live card needs iOS 16.2, or
  iPadOS 17. Android notifications are only in builds that found Firebase's
  `google-services.json`; the "Vesopa Drop - build" run says whether it did.

## Restaurants

Until the server has its own list of Vesopa Drop restaurants (next server
step), the restaurants are the Vesopa venues named at build time:
`--dart-define=DROP_VENUES=pontardawe-rfc,other-venue`, and
`--dart-define=DROP_API=...` for another server.

The pilot's name and photos live in `lib/data/pilot.dart`: on the tills the
venue is called "Pontardawe RFC", the café is Scrum V Café & Bistro. Its
dish photos are the café's own ("Photo: Scrum Five"), the same files Scrum V
Express carries, matched by dish name; a dish with no photo gets a drawn
card, never another dish's photo.

## Building

```
flutter pub get
flutter analyze
flutter test
flutter build apk --release   # testing phones only
```

CI (`.github/workflows/vesopa-drop-build.yml`): a pull request is tested, and
builds an APK for testing phones and an unsigned iPhone build. Store builds are
signed only when it is run by hand with "signed", and sent only with
"testflight" or "play" (`store/README.md`). It never submits for review.

Fonts: Inter and Space Grotesk, both SIL Open Font Licence (licences in
`assets/fonts`).
