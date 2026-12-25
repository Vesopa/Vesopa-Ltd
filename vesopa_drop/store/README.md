# Vesopa Drop: store submission pack

Everything the App Store and Google Play listings need. **Nothing here has
been uploaded or submitted.** The owner says when.

| | |
|---|---|
| App name | Vesopa Drop |
| iOS bundle id / Android package | `com.vesopa.drop` (owner, 2026-12-24) |
| App Store SKU | `VesopaDrop` |
| Version | 1.0.0 (build number set when the signed build is run) |
| Developer | Vesopa (Apple team G238FR2ZC9; the Vesopa Google Play account) |
| Category | Food & Drink |
| Price | Free; food is paid for per order, no in-app purchases |
| Privacy policy | https://vesopasoftware.com/apps/vesopa-drop (`vesopasoftware/site/apps/vesopa-drop.html`) |
| Support URL | https://vesopasoftware.com/apps/vesopa-drop#support |
| Account deletion URL (Play) | https://vesopasoftware.com/apps/vesopa-drop#delete |
| iOS | iPhone and iPad, iOS 15 or later; live card on the Lock Screen from iOS 16.2 and iPadOS 17 |

## Files

| File | For |
|---|---|
| `icon-512.png` | Play: app icon |
| `feature-graphic-1024x500.png` | Play: feature graphic |
| `screenshots/play-phone/*.jpg` | Play: phone screenshots (1080×1920, 6) |
| `screenshots/iphone-6.9/*.jpg` | App Store: iPhone 6.9" (1320×2868, 6) |
| `screenshots/ipad-13/*.jpg` | App Store: iPad 13" (2064×2752, 6) |

The App Store icon (1024×1024) is inside the build. Screenshots are the real
app drawn by Flutter (`test/zz_store_shots_test.dart`) with the live
pontardawe-rfc menu and its photos; the order, names and addresses in them
are made-up examples, not customers.

## Listing text

Today the only restaurant is Scrum V Café & Bistro, which takes collection
orders (delivery is off there), so the text promises delivery only "where the
restaurant offers it".

**Subtitle (App Store, 30 max):** Local food, ordered in a tap

**Short description (Play, 80 max):**
Order from local restaurants for collection or delivery, and follow it live.

**Full description:**

> Order It. Get It. Enjoy It.
>
> Vesopa Drop is the ordering app for local restaurants that run on Vesopa
> EPOS. Your order goes straight to the restaurant's own tills and kitchen
> screens.
>
> • Browse menus with photos and prices
> • Collect, or have it delivered where the restaurant offers delivery
> • Pay when you collect; pay for a delivery by card on the restaurant's
>   secure payment page, or in cash, as the restaurant offers
> • Follow your order live, from accepted to ready, and get updates with the
>   app closed if you turn them on
> • One account for every restaurant, signed in with an emailed code: no password
> • Saved addresses and your details filled in at checkout
> • Ordering as a guest works too
> • At home on tablets: your basket sits beside the menu when there is room,
>   and it works next to other apps
>
> Powered by Vesopa EPOS.

**Keywords (App Store, 100 max):** food,takeaway,order,collection,delivery,restaurant,local,cafe,Pontardawe,click and collect

**What's new (1.0.0):** First release.

The same text goes to both stores, so it names neither "iPhone" nor "Android"
(Apple refuses the names of other phones, guideline 2.3.10).

## iPad and tablets

- iPad: all four orientations, Split View, Slide Over and Stage Manager, in
  any window from 320 points wide. Turning or resizing it keeps the page, the
  basket and what was typed. iPhone: upright only.
- One window: a second Vesopa Drop window cannot be opened.
- Android tablets get the same layouts. Play takes tablet pictures too (at
  least 4, 16:9 or 9:16, 1080 to 7680 px a side). None are made yet; once they
  are in `screenshots/play-tablet`, add `"tenInchScreenshots":
  ["screenshots/play-tablet"]` to `images` in `play.json`.

## Permissions

Nothing is asked at launch, and ordering works the same if the answer is no.

| What | When it is asked |
|---|---|
| iPhone, iPad: notifications | Only after "Turn on" on an order's page, or the Order notifications switch on the Account tab |
| iPhone, iPad: Live Activities | The app asks nothing; iOS puts its own Allow or Don't Allow on the live card |
| Android 13 and later: `POST_NOTIFICATIONS` | The same two places as on iPhone |
| Android 16 and later: `POST_PROMOTED_NOTIFICATIONS` (the order as a Live Update at the top of the notifications) | Never; given at install |
| Android: `INTERNET`, and from Google's messaging library `ACCESS_NETWORK_STATE`, `WAKE_LOCK`, `com.google.android.c2dm.permission.RECEIVE` | Never; given at install |

No location, camera, contacts, photos or advertising ID.

## App Store: App Privacy answers

Tracking: **No.** Data linked to the user, not used for tracking, purpose
**App Functionality**: Contact Info (Name, Email Address, Phone Number,
Physical Address), Purchases (Purchase History), Identifiers (User ID,
Device ID). Nothing else. Export compliance: standard HTTPS only
(`ITSAppUsesNonExemptEncryption` is false in the build).

Device ID is the notification code Apple gives the device (and the live
card's own). It is kept only while order notifications are on, with the order
it is for, so it counts as linked. It goes 24 hours after the order is
finished, within 3 days at the latest, or at once when they are turned off in
the app. `ios/Runner/PrivacyInfo.xcprivacy` must give the same answers.

## Google Play: Data safety answers

Encrypted in transit: **Yes.** Users can request deletion: **Yes** (in the
app, and at the deletion URL above). No data shared with third parties for
their own use; the restaurant, its payment provider (Dojo/Teya),
postcodes.io and Google's Firebase Cloud Messaging (notifications) act as
service providers.

| Data type | Collected | Purpose | Optional |
|---|---|---|---|
| Name | Yes | App functionality, Account management | Required to order |
| Email address | Yes | Account management | Optional (account) |
| Phone number | Yes | App functionality | Required to order |
| Address | Yes | App functionality (delivery) | Only for delivery |
| Purchase history | Yes | App functionality | Required |
| User IDs | Yes | Account management | Optional (account) |
| Device or other IDs | Yes | App functionality (order notifications) | Optional (only if turned on) |
| Location, contacts, photos, health, messages, analytics | **No** | | |
| Card details | **No** (entered on the restaurant's payment page, not in the app) | | |

Device or other IDs is the code Google gives the app on that phone or tablet
(Google counts its Firebase installation ID here). "Processed ephemerally?":
No, it is kept as long as Apple's, above. "Optional" is true only while the
app asks Google for no code before the person says yes, so automatic start
must stay off in `AndroidManifest.xml`
(`firebase_messaging_auto_init_enabled` = `false`), Firebase Analytics out,
and "Turn on" needed on Android 12 and older too, where the phone itself asks
nothing.

Ads: **No.** Target audience: 13+. Content rating: answer the questionnaire
(food ordering only).

## Review access (both stores)

No sign-in is needed to order. Suggested note: *"No sign-in is needed: browse
a restaurant, add to the basket and order for collection, paying at
collection; please name the order "App Review". Orders go to a real
restaurant. The account is optional: on the Account tab enter any email you
can read and type the 6-digit code we email. Delete my account is on the same
tab."*

Add for Apple: *"Live order updates: after you order, the order's page opens.
On that page tap Turn on under "Get live updates on this order" and allow
notifications: the order's live card is then on the Lock Screen (iOS 16.2 or
later, iPadOS 17 or later) and in the Dynamic Island. Lock the device: the
card moves, with an alert, when the restaurant accepts the order and when it
is ready. Notifications are optional, only about that order, and can be
turned off on the Account tab. On iPad the app works in every orientation,
Split View, Slide Over and Stage Manager."* (The TestFlight run fills both in
for Apple, from `tool/ios_release.py`: change the two together.)

Add for Google: *"Live order updates: on the order's page tap Turn on under
"Get live updates on this order" and allow notifications. One notification
with a progress bar then follows the order. They are optional, only about that
order, and can be turned off on the Account tab."*

The card moves only when the restaurant moves the order, and a reviewer may
look while it is closed: attach a screen recording from a real iPhone to the
review notes.

## Logo ideas (owner, 2026-12-24: "give me 6 logos creating for Vesopa Drop")

`logos/`: six ideas in the app's ink and lime, each as an SVG mark, a
1024×1024 PNG icon (rounded, transparent corners) and a 1600×600 lockup with
the "vesopa drop" wordmark (Space Grotesk). None is used in the app yet: the
chosen one becomes the app icon and store icon (full-bleed square, no
transparency) once the owner picks.

1. Pin Drop: map pin with a V cut out
2. Speed V: V with speed lines
3. Takeaway Bag: food bag with a V
4. Droplet Tick: drop with a tick
5. VD Monogram: V inside a D
6. Drop In: arrow dropping into a bowl
