# Scrum V Café & Bistro website (`allsportcatering_website/`)

The website of Scrum V Café & Bistro, the café at Pontardawe RFC (Ynysderw
Road, Pontardawe, SA8 4EG). It is run by All Sport Catering, which trades as
Scrum V Café & Bistro. Customers read the menu, filter by the UK's 14
allergens, send an order for collection, book a table or send a message. The
café's staff answer them in a small admin at `/admin`. It is a client site
hosted by Vesopa. It is not part of the EPOS products and has no version
number. The repository folder keeps the old name.

- Live site: https://scrumvcafe.site (moved there 2026-12-08)
- Old address: https://allsportcatering.co.uk and www. send a 301 to
  scrumvcafe.site. The app does this itself. The old domain's DNS and its
  `hello@allsportcatering.co.uk` mailbox are kept.
- Admin: https://scrumvcafe.site/admin
- Contact shown on the site: hello@scrumvcafe.site, +44 1792 864811,
  Mon–Fri 9:00–18:00, closed at weekends.

## How it fits with the rest of Vesopa

- It runs on the **Vesopa Cloud box** (HestiaCP, `34.63.118.67`, DNS on
  `ns1/ns2.vesopa.com`), under the panel user whose contact email is
  `info@vesopasoftware.com`. The standing rule applies: the domain, web, DNS
  and mailbox are created the way a panel user creates them. Hestia, Exim and
  the mail set-up are never changed.
- It does not talk to the back office (`vesopa_server`), Vesopa Auth or any
  payment provider. The orders are requests only: nothing is paid online.
- The footer carries a "Powered by Vesopa" badge that links to
  vesopasoftware.com.
- The 3D hero and the type follow vesopasoftware.com's style (Archivo,
  Martian Mono, three.js). The logo and pictures were made for the café. Never
  reuse Vesopa's or another venue's pictures here, and never use the RFC crest.

## APIs and connections

### Routes the app serves (`app/server.js`, `127.0.0.1:5097`)

| Route | Who calls it | What it does |
| --- | --- | --- |
| `GET /` and static files | visitors | `index.html` and `photos/` |
| `GET /health` | deploy check | `ok` |
| `GET /api/site` | the site page | menu, allergens, opening hours, site notice (as the admin set them) |
| `POST /api/orders` | the site page | order request. Prices are worked out on the server, not trusted from the page |
| `POST /api/bookings` | the site page | table booking request |
| `POST /api/messages` | the site page | contact form |
| `GET /admin` | café staff | the admin page (`app/admin/index.html`) |
| `/api/admin/*` | the admin page | sign-in code, orders, bookings, messages (status per item), menu editor with allergens, opening hours, notice, notify email |
| any path on `allsportcatering.co.uk` / `www.` | old links | 301 to `SITE_URL` (`REDIRECT_HOSTS`) |

### Other servers and services

| Service | Direction | How | Where |
| --- | --- | --- | --- |
| Hestia NodeJS proxy (nginx) on the Vesopa Cloud box | visitors → proxy → app | HTTPS with Let's Encrypt, proxied to 127.0.0.1:5097, pm2 process `scrumvcafe.site` | `deploy.py` |
| Local sendmail (`/usr/sbin/sendmail`, Exim on the box) | app → mail | new orders, bookings and messages go to the notify address (hello@scrumvcafe.site). Admin sign-in codes go to the ADMIN_EMAILS address. The mail is delivered on the box. Mail to info@vesopasoftware.com bounces at the SMTP2GO relay (2026-12-08). | `app/server.js` (`SENDMAIL`, `FROM_ADDR`) |
| Vesopa Cloud box over SSH | GitHub Actions → server | login held in the "App Store Connect API" environment's secrets, askpass. Runs on `main` only. | `.github/workflows/allsportcatering-site.yml`, `deploy.py` |
| cdnjs (three.js r128) | visitor's browser → CDN | public script for the 3D hero, with an SVG fallback | `index.src.html` |
| Google Maps / Apple Maps | links only | the Contact section | `index.src.html` |

Secrets: `SCRUMV_RESEND_TO` (GitHub secret, the address used by
`resend-passwords`) and the server login in the workflow environment. None of
them is in this folder.

## Structure

```
allsportcatering_website/
  index.src.html     the whole site in one HTML file (source): hero, menu with the allergen
                     filter, basket (count, −/+, remove, empty), order, booking, contact, FAQ
  build.py           writes index.html from index.src.html and photos/ (run before each deploy)
  index.html         built output: never edit it by hand
  photos/            the café's own 3D food pictures (burger, breakfast, pie, chips, coffee; .webp)
  render/
    scenes.html      the 3D scenes the food pictures are rendered from
    render.js        renders scenes.html into photos/
  app/
    server.js        the Node app: site, public APIs, admin APIs, email, 301 for the old domain
                     (Node's built-in modules only, no npm install)
    admin/index.html the admin page (sign-in with an emailed 6-digit code)
  deploy.py          check / live / fix-dns / resend-passwords / test-mail on the Cloud box
```

On the server the data lives in `scrumvcafe.site/private/scrumv-data` (mode
700): `site.json`, `orders.json`, `bookings.json`, `messages.json`. Every
write is atomic. A redeploy keeps the data and backs it up first.

## Build, run, deploy

```
python allsportcatering_website/build.py                         # makes index.html
PORT=5097 DATA_DIR=./tmp-data node allsportcatering_website/app/server.js   # local run
node allsportcatering_website/app/server.js --test-mail          # test email (on the box)
```

Deploy from GitHub: Actions > **All Sport Catering - site** > mode:

- `check`: where the domain lives and what it serves now, plus the zone's
  @/www records. Changes nothing.
- `live`: creates the scrumvcafe.site web domain if it is missing, backs up,
  uploads `index.html` and the app, sets up pm2 and HTTPS, sets the old domain
  to forward, creates hello@scrumvcafe.site if it is missing (its password is
  emailed only, never printed), then checks.
- `fix-dns`: deletes only a `www` A record that sits beside a `www` CNAME in
  the allsportcatering.co.uk zone. That pair stops the zone loading.
- `resend-passwords`, `test-mail`: mail helpers.

The full notes are at the top of [deploy.py](deploy.py). Previews were made as
Claude artifacts first. The owner approves before anything goes live.

## Status

- 2026-12-07: live at allsportcatering.co.uk (PR #110). Logo, 3D, the café's
  own pictures, phone and hours, and the longer home page were done.
- 2026-12-08: basket with remove, allergen filter, address, the small admin
  (#129). The move to scrumvcafe.site with the old domain forwarding (#131).
  Admin sign-in by emailed code. The DNS fix for the zone that failed to load.
  The low-poly coffee cup hero (#139).

## What's left

- [ ] Confirm the scrumvcafe.site move, the code sign-in and the coffee-cup
  hero are all merged and deployed (`live`), then run `check`. Source:
  OWNER-REQUESTS.md, 2026-12-08 (these were open PRs). Waits on: the owner's
  OK, then a deploy.
- [ ] Confirm the allsportcatering.co.uk zone loads again after `fix-dns`
  (site and hello@ mail back). Source: OWNER-REQUESTS.md, 2026-12-08. Waits
  on: a `check` run.
- [ ] Real menu, prices and allergens (the menu is a sample; the café can edit
  it in /admin). Waits on: the café.
- [ ] Team intro and photo, the café's own food photos, bank-holiday hours.
  Waits on: the café.
- [ ] Company details and a privacy notice. The forms collect names and phone
  numbers, so a privacy notice is needed. Waits on: the café or owner for
  details, then code.
- [ ] Social media links when the café has accounts. None for now, by choice
  (2026-12-07).
- [ ] Mail from the box to info@vesopasoftware.com bounces at the SMTP2GO
  relay. That is why the admin uses hello@ for codes. Source:
  OWNER-REQUESTS.md, 2026-12-08. Waits on: the owner (the mail set-up is
  never changed from here).
