# Back office API (vesopa_server)

Every route the back office server answers: the back office pages, the tills, Vesopa Go, kitchen screens, kiosks and displays, the customer pages (menu, loyalty, wallet, pay, print, events), admin.vesopa.com, and webhooks. Written 2026-12-09 for the owner's request "note every API". The tables below are generated from the code by `vesopa_server/tool/api-inventory.js`. This text is `docs/BACKOFFICE-API.head.md`.

## How a caller proves who it is

| Caller | Credential | Where |
|---|---|---|
| A person in the back office | JWT from `POST /api/login` or Vesopa ID (`/auth/vesopa/*`): `sub`, `email`, `role`, `officeId`. It lasts 12 hours, or 30 days with "Keep me signed in". Sent as `Authorization: Bearer`. | `src/auth.js` `requireAuth` |
| The platform admin | The same JWT with `role: admin`. It acts for a venue with `?office_email=` or `?office_id=`. | `src/admin.js` (every `/api/admin/*`) |
| admin.vesopa.com | `ADMIN_SERVICE_KEY` as the Bearer. It is accepted only under `/api/admin*`, where it counts as the platform admin. | `src/auth.js` `adminService` |
| A till, Go, kitchen screen, display, kiosk or reader | A JWT with a `scope` (`terminal`, `kitchen`, and so on), issued when the device is commissioned or licensed. Session routes refuse any scoped token. | `requireTerminal`, `requireKitchen`, `requireDevice` |
| A loyalty member | A customer token from the loyalty app sign-in. | `src/loyalty_app.js` `requireCustomer` |
| Partners | Gift shop: `GIFT_SERVICE_KEY`. Metric and others: partner keys (`/partner/v1/*`). | `src/gift_integration.js`, `src/memberships.js` |
| Webhooks | Dojo HMAC over the raw body; Stripe, Teya and Google signatures. | `src/dojo.js`, `src/stripe.js`, `src/teya.js`, `src/wallet*.js` |

Which venue a request belongs to: the session's `officeId`. Its venue key is `offices.contact_email`, and most tables are keyed by that email.

## Permissions, now checked on the server (2026-12-09)

A back office login may have a role (Back office user roles). The role's keys used to only hide menu items. From the new back office release, `src/permission_gate.js` checks them on the server for every `/api` route. It applies to signed-in back office users who have a role. The platform admin and logins with no role are unrestricted, as before. Devices, customers and webhooks are not affected.

- **Changes** (POST, PUT, PATCH, DELETE) need the area's change key:
  - Catalogue: `catalogue.edit`
  - Programming, screens, till settings, kitchen, devices: `programming.edit`
  - Floor plan: `floor.edit`
  - Staff, logins, customers: `people.edit`
  - Offers, loyalty, gift cards, wallet: `commerce.edit`
  - Scheduled reports: `reports.schedules.edit`
  - Timesheets: `reports.timesheets.edit`
- **Reads** are open to the venue's users because pages share them (Screen Programming lists products), except for private data:
  - Staff and their PINs: `people.staff`
  - Back office logins and roles: `people.users`, `people.roles`
  - Customers: `people.customers` or a loyalty key
  - Sales, receipts, voids, open bills, reports and timesheets: a `reports.*` key. `dashboard.view` keeps the dashboard's own calls: `/api/live`, `/api/analytics/overview` (2026-12-10).
- **Reads by POST** count as reads: running or exporting a report, previewing an import or a price change, and the AI layout suggestion.
- **Areas with no key of their own** (2026-12-10) borrow the nearest one for changes; reads stay open:
  - Modules and the local link's settings: `programming.edit`
  - Memberships, classes and gym visits: `people.edit` (gym settings: `programming.edit`)
  - Events and tickets: `commerce.edit`
  - Dine-in orders are not covered and behave as before.

What the standard roles lose:

| Role | What it can no longer do |
|---|---|
| **Staff** ("Look, do not touch") | Read staff and their PINs, read sales and reports, or change anything. |
| **Accountant** | Change anything outside its scheduled reports. |
| **Manager** | Read back office logins and roles. Its menu already hid them. |
| **Owner** | Nothing. |

A custom role that could see a page but had no change key could save there before; now it is refused with "Your role does not include this."

## The new back office (/v2/) by area, and the API each area uses

| Area | Pages | Main routes |
|---|---|---|
| Home | Dashboard, Vesopa AI, Activity Log | `/api/live`, `/api/reports`, `/api/analytics/*`, `/api/dashboard/layout`, `/api/ai/*`, `/api/activity*` |
| Sales & Reports | Reports, Sales Overview, Sales Explorer, Till Report, Bill Report, Scheduled Reports | `/api/reports/*`, `/api/sales-explorer`, `/api/till-report`, `/api/bill-report`, `/api/sales`, `/api/receipts/*` |
| Menu & Products | Products, Departments, Sub Departments, Modifiers, Mix & Match, Price Levels, Import | `/api/products*`, `/api/departments`, `/api/groups`, `/api/modifier-groups`, `/api/mix-match*`, `/api/price-levels*`, `/api/import/*` |
| Till Setup | Screen Programming, Till & Printers, Receipt Designer, Table Designer, Finalise Keys, Tax, Error Reasons, Printer Categories | `/api/screens*`, `/api/till-settings`, `/api/branding`, `/api/floor*`, `/api/finalise-keys`, `/api/tax`, `/api/error-reasons`, `/api/print-categories`, `/api/fonts` |
| Stock | Stock Levels, Orders, Wastage, Adjustments, Stock Takes, Spot Checks, Recipes, Suppliers, Case Sizes | `/api/stock/*` |
| Customers & Loyalty | Customers, Promotions, Vouchers, Gift Cards, Deposits, Automation Rules, Loyalty Schemes, Loyalty Settings, Loyalty App, Wallet Passes, Cards, Memberships, Events, Gym | `/api/customers*`, `/api/promotions*`, `/api/vouchers`, `/api/gift-cards*`, `/api/deposits*`, `/api/rules*`, `/api/loyalty*`, `/api/loyalty-app*`, `/api/wallet/*`, `/api/cards/*`, `/api/memberships/*`, `/api/classes/*`, `/api/events*`, `/api/gym/*` |
| Payments | Card Payments, Tender & Gratuity | `/api/dojo-settings*`, `/api/teya*`, `/api/stripe*`, `/api/barclaycard*`, `/api/payment-providers`, `/api/qr-pay/*`, `/api/card-transactions`, `/api/tender-settings`, `/api/denominations` |
| Devices & Apps | Devices, Kitchen Screens, Virtual Printers, Vesopa Go, Vesopa Express, Your Menu Page, Menu, Table Codes, Online Orders | `/api/devices*`, `/api/terminals*`, `/api/lan/*`, `/api/backoffice/readers*`, `/api/display-adverts*`, `/api/go/device-modes*`, `/api/kitchen/*`, `/api/print-drives*`, `/api/tap/*`, `/api/express/*`, `/api/dinein/*` |
| Team | Staff, Staff Permissions, Timesheets, Staff Drinks, Back Office Users, Back Office User Roles | `/api/staff`, `/api/permission-groups*`, `/api/timesheets*`, `/api/staff-drinks`, `/api/users*`, `/api/user-roles*` |
| Settings & Admin | Modules, and for Vesopa: Offices, Licences, Modules, Support logins, Billing, Backups, Templates, Subscriptions, Feedback | `/api/modules*`, `/api/admin/*`, `/api/feedback` |

## Findings from the survey (2026-12-09)

1. **Fixed with the new back office: permissions were enforced only in the menu.**
   - Most keys (`catalogue.*`, `reports.*`, `people.*`, `floor.*`, most of `commerce.*` and `programming.*`) appeared nowhere on the server.
   - Any signed-in user of a venue could change products or read staff PINs directly.
   - See "Permissions" above.
2. **`/api/admin` safety depends on mount order.**
   - `adminLicenceRoutes`, `adminOverviewRoutes` and `appUpdates.adminRoutes` add no guard of their own.
   - They are safe only because `adminRoutes` (`router.use(auth, requireAdmin)`) is mounted first at `/api/admin` in `src/server.js`.
   - Keep that order, or give them their own guard.
3. **A duplicate route.**
   - `PUT /api/admin/offices/:id/subscription` is defined in both `src/admin.js` and `src/templates.js`.
   - The admin.js one wins, being mounted first.
4. **Legacy till routes trust `?office=`.**
   - Many `/till/*` routes take the venue's email as a parameter with no token: receipts, customers, products, `/till/orders`, `/till/kitchen/tickets` and end of day.
   - Since 2026-12-10 (`src/till_guard.js`) `/till/customers`, `/till/receipts*`, `/till/orders` and `/orders`, `/till/events`, `/till/voids`, `/till/wastage`, `/till/kitchen/tickets` and `/reports/end-of-day` take a terminal token when one is sent: the venue is then the token's, and a token that does not verify is refused. Without one they answer as before, with limits: no card number on a new till customer, no renaming another venue's customer, a refund only against this venue's receipt and within what is left, and no `source: 'go'` ticket. A per-venue switch, "require till token" (`epos_till_security`, off), will refuse token-less calls once the venue's tills send their token.
   - The commerce till routes need a terminal token only when `COMMERCE_REQUIRE_TERMINAL=1`.
5. **About 15 routes have no caller in the back office pages.** Examples:
   - `/api/voids`, `/api/screens/home`, `/api/analytics/clerks` and `/api/analytics/stock`
   - `/api/open-bills`, `/api/wallet/status`, `/api/wallet/diagnose`
   - `/api/loyalty/schemes/order`, `/api/customers/member-numbers/backfill`
   - `/api/admin/modules-prices`, `/api/stripe/location`

   Some are used by tools or other apps. They are the "Page" column's blanks among `/api` session routes.
6. **Three till routers are mounted under `/api`.**
   - Their real paths are `/api/till/screens`, `/api/till/modifiers`, `/api/till/fonts` and `/api/till/font`, not `/till/...`.
