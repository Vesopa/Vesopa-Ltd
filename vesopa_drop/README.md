# Vesopa Drop

**Order It. Get It. Enjoy It.** Vesopa's multi-restaurant ordering and
delivery app (iPhone, iPad, Android). Restaurants on Vesopa EPOS take orders
through it; the pilot is Scrum V Café & Bistro at Pontardawe RFC.

A separate app from Scrum V Express (`scrumv_express/`), which is untouched:
its own app ID `com.vesopaepos.drop`, its own code and its own workflow.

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
  free-over amount and minimum; card (the restaurant's own Dojo or Teya
  payment page), cash to the driver, or pay when collecting, as the
  restaurant allows; a note; "Remember my details on this phone". Orders go
  through the existing Vesopa online-order routes (`/delivery/order`,
  `/order`), so they reach the tills and kitchen screens; one
  Idempotency-Key per attempt, kept across retries, so an order is never
  placed twice. The server prices the order.
- **Live order page**: the restaurant's own progress (sent, accepted,
  ready, on the way with the driver's first name, delivered or collected),
  checked every 10 seconds; the scooter rides while it is out; Pay for a
  card order not yet paid; cash due to the driver. **Orders** tab: the
  orders placed on this phone.

Not yet (each says so in the app, nothing pretends to work): optional
account sign-in and saved addresses, favourites, reorder, ratings, push
notifications, a live driver map, the restaurant and driver screens, admin.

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

CI (`.github/workflows/vesopa-drop-build.yml`) is **build only**: it tests,
builds an APK for testing phones and an unsigned iPhone build. Nothing is
signed for a store or uploaded.

Fonts: Inter and Space Grotesk, both SIL Open Font Licence (licences in
`assets/fonts`).
