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
| iOS | iPhone and iPad |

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
> • Pay by card on the restaurant's secure payment page, or when you collect
> • Follow your order live, from accepted to ready
> • One account for every restaurant, signed in with an emailed code: no password
> • Saved addresses and your details filled in at checkout
> • Ordering as a guest works too
>
> Powered by Vesopa EPOS.

**Keywords (App Store, 100 max):** food,takeaway,order,collection,delivery,restaurant,local,cafe,Pontardawe,click and collect

**What's new (1.0.0):** First release.

## App Store: App Privacy answers

Tracking: **No.** Data linked to the user, not used for tracking, purpose
**App Functionality**: Contact Info (Name, Email Address, Phone Number,
Physical Address), Purchases (Purchase History), Identifiers (User ID).
Nothing else. Export compliance: standard HTTPS only
(`ITSAppUsesNonExemptEncryption` is false in the build).

## Google Play: Data safety answers

Encrypted in transit: **Yes.** Users can request deletion: **Yes** (in the
app, and at the deletion URL above). No data shared with third parties for
their own use; the restaurant, its payment provider (Dojo/Teya) and
postcodes.io act as service providers.

| Data type | Collected | Purpose | Optional |
|---|---|---|---|
| Name | Yes | App functionality, Account management | Required to order |
| Email address | Yes | Account management | Optional (account) |
| Phone number | Yes | App functionality | Required to order |
| Address | Yes | App functionality (delivery) | Only for delivery |
| Purchase history | Yes | App functionality | Required |
| User IDs | Yes | Account management | Optional (account) |
| Location, contacts, photos, health, messages, device IDs, analytics | **No** | | |
| Card details | **No** (entered on the restaurant's payment page, not in the app) | | |

Ads: **No.** Target audience: 13+. Content rating: answer the questionnaire
(food ordering only).

## Review access (both stores)

No sign-in is needed to order. Suggested note: *"No sign-in is needed: browse
a restaurant, add to the basket and order for collection, paying at
collection; please name the order "App Review". Orders go to a real
restaurant. The account is optional: on the Account tab enter any email you
can read and type the 6-digit code we email. Delete my account is on the same
tab."* (The TestFlight run fills this in for Apple.)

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
