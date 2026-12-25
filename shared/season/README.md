# The seasonal look ("Baubles")

Christmas, New Year's Eve and New Year on vesopaepos.com and vesopasoftware.com
(owner, 2026-12-24; design B on the canvas "Vesopa Christmas and New Year looks").
Baubles and snow, then a mirror ball with a countdown to midnight, then foil 2027
balloons and confetti, then back to the regular sites.

- **The switch:** admin.vesopa.com > Websites > Seasonal look
  (`vesopa_admin/src/season.js`, `views/websites.ejs`): follow the dates or show one
  look now, the four dates, each site on or off, movement, the countdown, and
  "Back to regular now". The sites read it from `https://admin.vesopa.com/public/season.json`.
- **By itself:** the dates are UK time. From the last one (7 January 2027) nothing
  shows, even if admin cannot be reached.
- **To look before it is live:** add `?season=christmas`, `eve`, `newyear` or `off` to
  either home page. Only whoever opens that address sees it.
- **Where:** the home pages in full; the other vesopaepos.com pages get a few small
  baubles beside the text on wide screens; checkout, trial, accounts, orders, download,
  help, training, careers and the client portal stay plain.
- **The opening** (`opening.js`): ten seconds of "Merry Christmas" with a button that
  fills in Vesopa Lime, gold and red, before the first page a visitor opens, once
  for each visitor and never for somebody who comes from vesopa.com or the other
  site. It follows the switch above (Christmas look on, movement on). To see it
  again: `?opening=1`. The button leads to the film on vesopa.com (`vesopa_com/`),
  and so does "See our 2026" beside the greeting.
- **What it leaves alone:** the logo, headlines, buttons, links and prices. It puts back
  every word it hides, keeps only that the opening was seen, and stands still for
  anyone who asks for less motion.

This folder is the canonical copy. After a change:

    python3 tool/sync_season.py          copies it into both sites
    python3 tool/sync_season.py --check  says if a copy is out of step
    node --test shared/season/test/*.test.js

| Site | The files | Where it is loaded |
| --- | --- | --- |
| vesopaepos.com | `vesopa_web/public/library/season/` | `views/partials/header.ejs` |
| vesopasoftware.com | `vesopasoftware/site/season/` | `site/index.html` (home page only) |

Next year: set the dates in admin, and draw a new balloon picture for the year
(`img/2027.webp` shows only when New Year starts in 2027). The pictures were rendered
for this design; the logo and mark are never part of them.
