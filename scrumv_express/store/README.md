# Scrum V Express: store submission pack

Everything the Google Play and App Store listings need, and the steps to send
a build. **Nothing here has been uploaded.** The owner must say so before
anything goes to a store.

| | |
|---|---|
| App name | Scrum V Express |
| Android package / iOS bundle id | `com.vesopaepos.scrumvexpress` |
| Version | 1.0.0 (build number set when the signed build is run) |
| Developer | Vesopa Ltd (Apple team G238FR2ZC9; the Vesopa Google Play account) |
| Category | Food & Drink |
| Privacy policy | https://scrumvcafe.site/privacy (page in `allsportcatering_website/app/privacy.html`; live since 2026-12-17) |
| Support URL | https://scrumvcafe.site (owner, 2026-12-17); email hello@scrumvcafe.site |
| Price | Free (owner, 2026-12-17); food is paid for per order, no in-app purchases |
| Android | minSdk / targetSdk from Flutter 3.47 (Android 15 target, as Play requires) |
| iOS | iOS 15.0 or later, iPhone and iPad |

## Files in this folder

| File | For |
|---|---|
| `icon-512.png` | Play: app icon (512×512) |
| `feature-graphic-1024x500.png` | Play: feature graphic |
| `screenshots/play-phone/*.jpg` | Play: phone screenshots (1080×1920, 8) |
| `screenshots/iphone-6.7/*.jpg` | App Store: iPhone 6.7" (1290×2796, 8) |
| `screenshots/ipad-13/*.jpg` | App Store: iPad 13" (2048×2732, 8; needed because the app runs on iPad) |
| `menu-snapshot.json` | The live pontardawe-rfc menu the screenshots were drawn from |

The App Store icon (1024×1024) is inside the build. Screenshots are the real
app drawn by Flutter with the live menu and the owner's photos; the orders,
names, group and rewards card in them are made-up examples, not customers.
To redraw them: see the top of `test/zz_store_shots_test.dart`, then
`python3 tool/store_shots.py <dir>`. Icons: `python3 tool/make_icons.py`.

## Listing text

Launch is **collection only** (owner, 2026-12-17), so the text promises no
delivery. When the café switches delivery on, add it back in the next
version's text and redraw the screenshots (`test/zz_store_shots_test.dart`).

**Short description (Play, 80 max):**
Order ahead from Scrum V Café & Bistro at Pontardawe RFC and collect.

**Subtitle (App Store, 30 max):** Order ahead, collect hot

**Full description:**

> Order breakfasts, burgers, wraps, jackets, loaded fries and coffee from
> Scrum V Café & Bistro, the clubhouse café at Pontardawe RFC.
>
> • Order ahead and collect as soon as it is ready, or at a time you pick
> • Follow your order live, from accepted to ready to collect
> • Order together: start a group, share the code, everyone adds their own food, one order
> • Favourites and order again
> • Pay by card on a secure payment page, or at the counter
> • Club rewards: show your card at the till to earn and spend points
> • Allergen information on each dish
>
> For the café team, Restaurant mode handles live orders, stock, prices
> and sales, signed in with a Vesopa staff account.
>
> Powered by Vesopa EPOS.

**Keywords (App Store, 100 max):** cafe,food,collection,takeaway,click and collect,breakfast,Pontardawe,rugby,coffee,order

**What's new (1.0.0):** First release.

## Google Play: Data safety answers

Data is **encrypted in transit** (HTTPS only). Users **can request deletion**
(in the app, and by email). No data is shared with third parties for their own
use; Vesopa Ltd, Dojo/Teya and postcodes.io act for the café (service
providers, which Play does not count as sharing).

| Data type | Collected | Purpose | Optional |
|---|---|---|---|
| Name | Yes | App functionality (orders), Account management | Required to order |
| Email address | Yes | Account management | Optional (account / rewards) |
| Phone number | Yes | App functionality | Required to order |
| Address | Yes | App functionality (delivery) | Only for delivery |
| Financial info → Purchase history | Yes | App functionality, Account management | Required |
| User IDs | Yes | Account management (account, rewards card) | Optional |
| Location, contacts, photos, health, messages, device IDs, app activity analytics | **No** | | |
| Financial info → Credit card / other | **No** (card details go to Dojo/Teya's page, not the app) | | |

Ads: **No ads.** Content rating: answer the questionnaire (no violence etc.;
the app sells food only, no alcohol ordering shown unless the menu adds it).
Target audience: 13+. App access for review: see "Review access" below.

## App Store: App Privacy answers

Tracking: **No.** Data linked to the user, not used for tracking, purpose
**App Functionality** (and Account for email/user ID):
Contact Info (Name, Email Address, Phone Number, Physical Address),
Purchases (Purchase History), Identifiers (User ID). Nothing else.

Export compliance: uses only standard HTTPS (exempt). `ITSAppUsesNonExemptEncryption`
can be answered "No" in App Store Connect.

Account deletion (guideline 5.1.1(v)): Account → Delete my account (immediate),
and Rewards → ⋮ → Delete my rewards membership (filed with Vesopa Auth, email
confirmation). **Both need the Scrum V Express server parts live** (see below).

## Review access (both stores)

Restaurant mode needs a Vesopa staff account. Before submitting, the owner
makes a reviewer account in the Vesopa back office for the pontardawe-rfc
venue with a Manager role, and puts its email and password only in the store
consoles' review notes (never in this repo). Customer mode needs no login:
reviewers can browse, add to basket and order for collection (pay at the
counter), and the café should expect a test order from Apple/Google; say so
in the notes and ask them to use the name "App Review".

Suggested note: *"Customer mode: no sign-in needed. Restaurant mode is for the
café's staff: tap Restaurant on the first screen, then Sign in with Vesopa,
using the account below. Card payment opens the café's payment provider's page
(Dojo); please use Collection, pay at the counter, for a test order."*

## Before any upload: what must be live first

All live since 2026-12-17 (back office run 50124252809, café site run
50122341761; details in docs/OWNER-REQUESTS.md):

1. **Server**: delivery, Restaurant sign-in, saved addresses, account deletion,
   groups and rate limits answer on https://menu.vesopa.com. Done.
2. **Vesopa Auth**: Scrum V Express client made, `VESOPA_AUTH_DELIVERY_CLIENT_ID`
   set. Done.
3. **Restaurant mode settings**: launch is **collection only** (owner,
   2026-12-17). Delivery stays off (the app says "Delivery is not available
   just now" and uses Collection) until the café sets postcode, fee, area and
   minimum and switches it on; no new build needed for that.
4. **Café site**: https://scrumvcafe.site/privacy answers. Done.

## Building the signed release (CI)

The signed jobs use the "App Store Connect API" environment, which only runs on
`main`, so the branch must be merged first. Then Actions → **Scrum V Express -
build** → Run workflow on `main`, tick **signed**, set **build number** (1 for
the first upload; higher each time). Artifacts:

- `scrumv-express-android-release`: `scrumv-express.aab` (signed with the
  shared Vesopa upload key, checked with jarsigner and that it is not the debug
  key) and `mapping.txt`.
- `scrumv-express-ios-release`: `Scrum V Express.ipa` (Apple Distribution,
  App Store profile made by the run) and `dSYMs.zip`.

Nothing is uploaded by the workflow.

## Google Play steps

1. Play Console (Vesopa account) → Create app: "Scrum V Express", App, Free,
   accept declarations.
2. App signing: use Play App Signing; the upload key is the shared Vesopa
   upload key the AAB is signed with.
3. Store listing: text above, `icon-512.png`, `feature-graphic-1024x500.png`,
   the 8 `play-phone` screenshots; category Food & Drink; contact
   hello@scrumvcafe.site; privacy policy URL.
4. App content: privacy policy, ads (No), app access (review account),
   content rating, target audience (13+), data safety (table above),
   government/financial/health: none.
5. Testing → Internal testing → Create release → upload the AAB and
   `mapping.txt` → testers → roll out. Check on a real phone.
6. New personal Play developer accounts need closed testing (12 testers, 14
   days) before production; a company account does not. Then Production →
   Create release → same AAB → Review.

## App Store steps

1. App Store Connect → Apps → **+ New App** (the record must exist before an
   upload): iOS, name "Scrum V Express", English (UK), bundle id
   `com.vesopaepos.scrumvexpress` (the signed run registers it), SKU
   `scrumv-express`, Full access.
2. Upload the IPA with Transporter (Mac) or `xcrun altool --upload-app`, or add
   an upload step to the workflow later. Wait for processing.
3. TestFlight: add internal testers, install, check customer and restaurant
   flows on a real iPhone.
4. App information: category Food & Drink, privacy policy URL, App Privacy
   answers above, age rating questionnaire.
5. Version 1.0.0: screenshots (iPhone 6.7" and iPad 13"), description,
   keywords, support URL, review notes and the review account, choose the
   build, export compliance "No".
6. Submit for review; release manually after approval.
