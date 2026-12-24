# Scrum V Express

The delivery and collection app for Scrum V Café & Bistro (Pontardawe RFC),
powered by Vesopa EPOS. One app, two modes:

- **Order food** (customers): Home (greeting, open hours, the café's offers,
  categories, club favourites, picked for you by time of day, order again,
  favourites), the café's live Vesopa online menu with the café's own dish
  photos, smart search ("veggie", "burger under 12"), add-ons and notes,
  delivery or collection now or at a chosen time, card online or cash on
  delivery, **order together** (one shared basket by code, the host checks out
  once), live tracking with in-app alerts, **Club rewards** (the club's own
  Vesopa loyalty card, points and QR for the till), an optional account.
- **Restaurant** (staff, with their own Vesopa account): live orders, accept,
  reject or refund, mark ready, **collected**, assign a driver; drivers see only
  their own jobs; sold-out switches, **prices** (a manager's change is the tills'
  price too), stock levels, sales, order history, **team and permissions**, and
  the delivery settings.

Look: the website's red `#F51F35`, black `#111111`, white and `#F7F6F4`, Oswald
headings, Inter text, the Kaushan "Scrum V" script (all OFL, licences in
`assets/fonts`). Dish photos are the owner's own ("Photo: Scrum Five") from the
website, matched by dish name in `lib/customer/data/dish_photos.dart`; a dish
with no photo gets a drawn red card, never another dish's photo. Screens:
[docs/PREVIEW.md](docs/PREVIEW.md).

There is no separate order system: every order is a Vesopa online order
(`vesopa_server/src/dinein.js`), so it appears on the tills and kitchen
screens exactly like a QR or kiosk order. The delivery parts are in
`vesopa_server/src/delivery.js` (tests: `vesopa_server/test/delivery.test.js`).

## Building

```
flutter pub get
flutter analyze
flutter test
flutter build apk --release   # testing phones only; see below
```

`--dart-define=SCRUMV_API=...` and `--dart-define=SCRUMV_SLUG=...` point a
build at another server or venue. The defaults are `https://menu.vesopa.com`
and `pontardawe-rfc`.

**Build only.** The owner has not approved a store release. CI
(`.github/workflows/scrumv-express-build.yml`) tests and builds both phones and
keeps an Android APK for testing phones; nothing is uploaded to Play or the
App Store, and the Android release build is signed with the debug key.

## Before it can be used live

1. Deploy the server changes (`delivery.js`, `dinein_groups.js`,
   `schema_menu_dinein_delivery.sql`, `schema_menu_dinein_groups.sql`).
2. Run `vesopa_auth/schema/schema_031_scrumv_express_client.sql` and set
   `VESOPA_AUTH_DELIVERY_CLIENT_ID` on the server to the client id it prints,
   so staff can sign in with Vesopa.
3. In Restaurant mode › Settings: the venue postcode, the delivery fee product
   (a "Delivery" product in the catalogue), the area, then switch Delivery on.
4. Give drivers the **Driver** role in the back office (Users).

## Not in this version

- Push notifications. The server side is ready (`POST /api/delivery/staff/push`
  stores the phone's token and drivers are notified when assigned), but the app
  needs its own Firebase app for `com.vesopaepos.scrumvexpress`, which is a
  change to the Vesopa Firebase project and waits for the owner's go-ahead.
  Until then Restaurant mode refreshes every 10 seconds while it is open and
  buzzes when a new order arrives.
- Order-together is shared by a code (and the phone's share sheet). A link
  that opens the app straight into the group needs a web join page and app
  links, not built yet.
- Allergens: the live menu marks 26 dishes as checked with empty lists (the
  Front Row's toast and eggs included), so the app shows "please call the
  café" for those rather than "no allergens". Fix the lists in the back office.
- Stripe: Vesopa online ordering takes cards through the venue's own provider
  (Dojo or Teya). Stripe is not part of Vesopa ordering.
- A live driver map: the customer sees "on the way" and the driver's first name.
