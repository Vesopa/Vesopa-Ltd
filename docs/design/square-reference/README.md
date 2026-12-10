# Square Dashboard reference for the back office Home (/v2/)

These are reference screenshots for the back office Home redesign.

- **Asked by:** the owner, 2026-12-10.
- **The ask:** "follow the styles of SquarePos UI and their spaces and typography style and brand our own colours".
- **Source:** the owner's phone recording of app.squareup.com (Google Drive, 8 min 44 s).
- **How it was analysed:** with Gemini (`gemini-flash-latest`). The video was re-encoded to 480 px at 2 fps and sent inline. Frames were then pulled at the moments Gemini named.
- **Where the dashboard is:** the first 7 minutes are Square's sign-up and password reset. The dashboard is at 07:03–08:44.

These images are for reference only. Nothing of Square's (logo, artwork, wording) is used in the product.

| File | Time | What it shows |
| --- | --- | --- |
| `01-loading-skeleton-0716.jpg` | 07:16 | Loading: grey blocks shaped like the cards that are coming, with no spinner |
| `02-home-first-view-0736.jpg` | 07:36 | Home on a phone, first view: the "Home" title pill, a rotating AI hint, the "Get something done" bar, then "Set up your business to start selling, 0 of 6 steps completed" |
| `03-home-task-cards-0741.jpg` | 07:41 | Task cards: icon, bold title, one grey line, then a pill button |
| `04-ai-bar-get-something-done-0746.jpg` | 07:46 | The "UP NEXT" card (green overline), the black "Try it out" pill, and "Dismiss" as plain text |
| `05-ai-bar-rotating-hint-0750.jpg` | 07:50 | The hint above the AI bar changes ("See what changed since last week, and why") |
| `06-announcement-modal-0731.jpg` | 07:31 | A one-off announcement: a timeline with dots and a single wide pill button |
| `07-menu-drawer-0807.jpg`, `08-menu-drawer-pages-0810.jpg` | 08:07–08:10 | The menu: business name, setup progress, then Home, Chats, Pages and Channels with outline icons |
| `09-page-loading-spinner-0825.jpg` | 08:25 | Opening a page: a plain spinner in the middle of a blank page |

## What Gemini measured

| Element | Square |
| --- | --- |
| Side margin | 16 px |
| Gap between cards | 12–16 px |
| Padding inside a card | 16–20 px |
| Card corners | 12–16 px |
| Card edges | Hairline 1 px border, no shadows (shadows only on modals) |
| Buttons | Full pills: solid black primary, soft grey secondary, plain-text "Dismiss" |
| Page title | About 18–20 px, bold |
| Card title | 15–16 px, semibold |
| Body text | 13–14 px, grey, line height 1.4 |
| Overline ("UP NEXT") | 11–12 px, capitals, bold, accent colour |
| Progress line | 12–13 px, muted ("0 of 6 steps completed") |
| Font | Square's own neo-grotesque |

## What Vesopa took from it

The owner chose: Archivo with Inter, the Vesopa paper page, ink pills with a lime accent, and "C".

| Square | Vesopa /v2/ Home |
| --- | --- |
| "Good morning" home with a few cards | Greeting, quick jobs and the Vesopa AI bar, then Set up your venue (until done), Today, Needs your attention and Top products. Everything else is under "+ Add cards" |
| "Get something done" bar with a rotating hint | "Ask Vesopa AI anything" with a rotating hint. A question opens the Vesopa AI page and is asked there |
| "Set up your business, 0 of 6", with an UP NEXT card | "Set up your venue, N of 6": products, till screen, staff, a till, a card payment, printing and receipts. Has Dismiss, plus "Show another" to see a different next step |
| Hairline cards, 16 px corners, no shadows | The same, on Vesopa paper `#F2EFE6`, with white (night: `#151A13`) cards |
| Black pills | Ink `#0B0E0A` pills by day, lime `#A5C715` pills by night. Lime is used for the active menu item, the AI sparkle, progress and focus |
| Square's font | Archivo for headings and figures, Inter for text. Both are self-hosted |
| Skeleton loading | The Home placeholder is laid out like the real cards. Each card has its own placeholder and its own "Try again" |

Screenshots of the result, in day and night at phone, iPad and desktop sizes, are in `../backoffice-v2-home/`.
