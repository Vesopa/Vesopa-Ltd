# Back Office V2 — UI fixes from the owner's iPad recording (2026-12-15)

Source: the owner's narrated recording `UI Issues/BackOfficeV2UIFixes.mp4`
(10 min, iPad portrait, Chrome). Transcribed and listed with Gemini, then
checked frame by frame. Each task gives the **time in the recording** where it
was raised and an **after** picture (`after/Txx.jpg`, iPad size 1024 × 1366
unless said otherwise).

The after pictures use **made-up demo data** (The Vesopa Kitchen, fictional
names, example.com addresses): the recording shows real members, staff and
till addresses, so its frames are not kept in this public repository. A
private before-and-after page was given to the owner instead.

## Decisions (owner, 2026-12-15)

| Question | Answer |
|---|---|
| iPad layout | Keep the dark icon rail; the pages column folds away and slides over the page when an area is tapped. Lists turn into the phone's cards whenever the page area is narrow, on any device. |
| First-time guide | A short tour on the first visit to each page (Next / Back / Skip), long page text behind an ⓘ button, and a **Guide** page that lists every page and replays any tour. |
| Settings | Settings opens a hub of tiles (Card payments, Devices, Till & printers, Receipt, Tax, Tender, Logins, Modules, Accounting…). Pages also stay in their own areas. |
| Screen Programming on iPad/Android | Next round at first; then "complete everything" (2026-12-16), so done in this round. |
| Later, mid-build | iOS-style motion for touch, tabs, drag, hold and opening; every component on one size system; buttons sized to their words, short words when tight; tests that check all of it. |

## Root cause of most of the video

On an iPad (1024 px wide) the rail (76 px) and the pages column (240 px) both
stayed open, so the page itself was only ~690 px wide. The phone rules (cards
instead of tables, one-line rows that swipe) only switched on when the
*screen* was under 760 px, so the iPad got desktop tables squeezed into 690 px:
sideways scrolling, words breaking, buttons wrapping.

Fixed by (1) folding the pages column away on tablets and small laptops
(≤ 1280 px, or a touch screen ≤ 1400 px), and (2) switching the phone's page
layout on by the width of the **page area**, not the screen:
`tool/build-v2-narrow.js` copies every phone rule into
`public/v2-narrow.css` as a container query on `<main>` (≤ 1000 px). One set of
rules, so phone and iPad can never drift apart again. After changing a phone
rule in `style.css` or `v2.css`, run `node tool/build-v2-narrow.js`.

## Task list

☑ done

### A. Layout foundation
- ☑ **A1 / T10** Pages column folds away on tablets; tapping an area (or the area's name in the bar) slides its pages over the page; choosing one closes it. — 01:44 — ![](after/T10.jpg)
- ☑ **A2** The page area decides the layout (container query), so the iPad gets the phone's cards and one-line rows. Any list still too wide for the page becomes cards too.

### B. Everywhere
- ☑ **T01** The real Vesopa V on the rail (from logo.svg), no lime box. — 00:06 — ![](after/T01.jpg)
- ☑ **T02** No "Ctrl K" on touch screens; ⌘K on a Mac. — 00:17
- ☑ **T03** Find anything: rows divided by lines, the chosen row lit with a lime edge. — 00:21 — ![](after/T03.jpg)
- ☑ **T04/T05** Top bar on one line (place, search, ?, Classic, Feedback), the round corner button on its middle line. — 00:41 / 00:46
- ☑ **T11** Buttons never break their words; a button that has no room uses its short word ("Classic back office" → "Classic", "Choose a photograph" → "Choose"). — 01:56 — ![](after/T11.jpg)
- ☑ **T26** Long page text behind ⓘ on every screen; a first-visit tour on every page; a **Guide** page (Home > Guide) with every page, Open and Show me; **?** in the bar replays the page's tour. — 05:40 / 05:50 — ![](after/T26.jpg) ![](after/G1.jpg)
- ☑ **T28/T33** Tabs: an indicator that slides to the chosen tab, words never change weight, one line that swipes, 44 px high. — 07:00 / 08:32 — ![](after/T28.jpg) ![](after/T33.jpg)
- ☑ **T30** Venue logo: no circle, 6 px corners, its own background. (No logo in the demo data, so the after picture shows initials.) — 07:35

### C. Home
- ☑ **T06** Quick jobs on one line that swipes. — 00:54 — ![](after/T06.jpg)
- ☑ **T07** Customise on the same line as the date range. — 01:06
- ☑ **T08** Site and till filters on one aligned row, 40 px. — 01:16
- ☑ **T09** Touch or slide along the takings line: the hour (or day) and its takings show, with a marker. — 01:28 — ![](after/T09.jpg)

### D. Sales & Reports
- ☑ **T12/T13** Sales Explorer: From, To, Department and Search in one row on a tablet (a sheet on a phone); Department is a list of the venue's departments from the server, and choosing one searches. — 02:38 / 02:46 — ![](after/T12.jpg)
- ☑ **T14** Bill Report receipt: fits the screen, four buttons on one line. — 03:10 — ![](after/T14.jpg)

### E. Menu & Products
- ☑ **T15** Products: one card per product, no sideways swipe. — 03:34 — ![](after/T15.jpg)
- ☑ **T16** Departments: cards. — 03:50 — ![](after/T16.jpg)
- ☑ **T17** Sub Departments: one tidy line each, one Edit. — 03:58 — ![](after/T17.jpg)
- ☑ **T18** Modifiers: cards. — 04:06 — ![](after/T18.jpg)
- ☑ **T19** Price Levels: fields and buttons on the size system; Preview sized to its words. — 04:22 — ![](after/T19.jpg)
- ☑ **T20** Import: buttons aligned, 40 px. — 04:42 — ![](after/T20.jpg)

### F. Till Setup
- ☑ **T21** Screen Programming on iPad and Android, in the page: a touch screen never sends the editor to a window of its own (no handover card, no Own window key); the grid comes first and the venue-wide choices after it; the help speaks of taps; tapping a key slides its settings up from the bottom with Done, the key kept in view. Desktop unchanged. Test: `test/backoffice-v2-screens-touch-browser.test.js`. — 04:54 — ![](after/T21.jpg)
- ☑ **T22** Receipt Designer: preview under the form when narrow. — 05:02 — ![](after/T22.jpg)
- ☑ **T23** Table Designer: the room's tools on one line that swipes; Save and Discard float at the right. — 05:10 — ![](after/T23.jpg)
- ☑ **T24** Finalise keys / Tax / Error reasons: one line per item, one Edit (Delete is in its sheet). — 05:20 — ![](after/T24.jpg)
- ☑ **T25** Printer categories: text behind ⓘ. — 05:40 — ![](after/T25.jpg)

### G. Customers, Payments, Devices, Team, Settings
- ☑ **T27** Customers: one Edit only (an older rule showed Edit twice and kept Delete). — 06:12 — ![](after/T27.jpg)
- ☑ **T29** Connect to Xero opens Xero in its own window (tab on an iPad); it closes itself when done and this page shows the connection; coming back to the tab refreshes it too. — 07:15 — ![](after/T29.jpg)
- ☑ **T31** Loyalty Schemes: cards titled by the scheme's name (a bare count was the title). — 07:54 — ![](after/T31.jpg)
- ☑ **T32** Devices, Needs a look: one plain sentence per device, kind/version/address quietly underneath. — 08:25 — ![](after/T32.jpg)
- ☑ **T34** Your Menu Page: two columns of short fields wherever there is room. — 09:06 — ![](after/T34.jpg)
- ☑ **T35** Staff permissions, Timesheets, Logins, Roles: cards, no swipe. — 09:24 — ![](after/T35.jpg)
- ☑ **T36** Settings hub (Settings & Admin > All settings): every settings page as a tile, plus this device's appearance, language and currency. — 09:40 — ![](after/T36.jpg)
- ☑ **T37** Same usability on phone, iPad and desktop: one set of rules for all three, checked by the test below. Phone views: — 09:55 — ![](after/T37.jpg)

### H. Motion, sizes and tests (asked mid-build)
- ☑ **H1** iOS-style motion: a press shrinks and dims at once and springs back; a held list card lifts; tabs and segments slide; windows open with a soft spring; the tour's light glides between parts. All off with "reduce motion".
- ☑ **H2** One size system: buttons 32 / 40 / 44 (tabs 44, fields ≥ 40), sized to their words, never stretched across a card; short words when tight.
- ☑ **H3** `test/backoffice-v2-sizes-browser.test.js`: every page at phone (390), iPad (1024) and desktop (1440) with made-up demo data (`test/fixtures/backoffice-v2-demo.json`). Fails on sideways scrolling, broken button words, off-system heights, stretched buttons, the pages column taking room on an iPad, and tables that scroll instead of cards. 186 page views pass.

## Round 2 — the owner's iPad and Android notes (2026-12-17)

From two iPad screenshots and messages after the first round went live. Same
made-up demo data for the pictures (`after/Rxx.jpg`).

- ☑ **R01** iPad: the pages column "hangs" when closed by tapping outside it. Safari turned a touch that moved a little into a scroll of the page under the dim, and sent no click. Now the dim takes no scrolling and closes the column as the finger lifts; the click Safari sends after it is swallowed, so nothing under the dim is pressed; a swipe left closes it too.
- ☑ **R02** Android top bar: the page's name only, Find, Feedback and Full screen as round buttons. Two iPad rules from round 1 were also reaching phones and squeezed the name to "Das…". — ![](after/R02.jpg)
- ☑ **R03** Long lists (Products, Customers): the first 40 drawn at once, grey rows at the end, the next 60 drawn 1500 px before the end is reached. Filters, counts and "All" still act on every row. Other lists get the page skeleton while loading.
- ☑ **R04** One height for every control: 44 px on a touch screen, 40 px with a mouse, for buttons, dropdowns, text boxes, toggle chips and round icon buttons alike; small buttons (36 / 32) only inside lists and cards. Screen Programming's bar in three tidy rows. — ![](after/R04.jpg)
- ☑ **R05** Devices: Live is a chip of the row's height with a small switch, no ring of its own; no gap between the title and the tools. Toolbar switches everywhere (Preview, Tills open on this, opening hours' Closed) the same. — ![](after/R05.jpg)
- ☑ **R06** Devices, Latest changes: the date said once (the page read the phone card's summary cell as the date).
- ☑ **R07** Customers on a wide screen: one face per row (the cards' copy of the face showed in the tick column too). — ![](after/R07.jpg)
- ☑ **R08** Tours: a tour seen on one device is not shown on the person's other devices (kept with them on the server, `GET/PUT /api/dashboard/tours`); the Guide drops its "New here?" card once they have been shown round, and pages already seen say "Again".
- ☑ **R09** The tour's light follows its part when a phone's page scrolls, and finds it again if the list is redrawn.
- ☑ **R10** Every page checked at iPad (1080 × 810, touch) and Android phone (360 × 780): Activity Log's Live, Bill Report's Export beside Filter, loyalty tiers and menu sections' icon buttons, event check-in, the QR page's tools on a small phone. Phones show figures two to a row; Gym's tabs swipe on one line. — ![](after/R10.jpg)
- ☑ **R11** Tests: `test/backoffice-v2-round2-browser.test.js` (all of the above in a browser), the size test now fails any row whose controls are not one height, and `home-summary.test.js` checks the tours store.

## How to check

On the iPad, open https://backoffice.vesopaepos.com/v2/ (once deployed) and go
down this list, comparing with the after pictures. Tap **?** at the top of any
page for its tour; Home > **Guide** lists every page.
