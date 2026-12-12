# Scrum V Express

The delivery and collection app for Scrum V Café & Bistro (Pontardawe RFC),
powered by Vesopa EPOS. One app, two modes:

- **Order food** (customers): the café's live Vesopa online menu, delivery or
  collection, card online or cash on delivery, live tracking, an optional
  account with saved addresses (and account deletion).
- **Restaurant** (staff, with their own Vesopa account): live orders, accept,
  reject or refund, mark ready, assign a driver; drivers see only their own
  jobs (picked up, delivered with a cash check, could not deliver); sold-out
  switches, stock levels, sales, and the delivery settings.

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

1. Deploy the server changes (`delivery.js`, `schema_menu_dinein_delivery.sql`).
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
- Stripe: Vesopa online ordering takes cards through the venue's own provider
  (Dojo or Teya). Stripe is not part of Vesopa ordering.
- A live driver map: the customer sees "on the way" and the driver's first name.
