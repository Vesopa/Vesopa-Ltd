# Members' card artwork (any venue)

Draws the art for a venue's members' card in every size the card needs:
Apple Wallet strip, Google Wallet hero, the card in the app, the Apple Watch
app and the Wear OS app. Everything is original vector art drawn in code
(`designs.js`); the only picture used is the venue's own crest, placed
exactly as the venue supplied it (standing rule: never redraw or generate a
club crest). No photos, no AI pictures.

```powershell
node vesopa_loyalty/tool/card_art/render.js PontardaweRFC                    # all designs, to choose from
node vesopa_loyalty/tool/card_art/render.js PontardaweRFC poster black       # one design, one colour style
python -I vesopa_loyalty/tool/card_art/install_looks.py PontardaweRFC pontardawe-rfc night=black day=white
```

The renders (`<Venue>/store/wallet/designs/`) are gitignored: they are drawn
again in a minute. `install_looks.py` copies the chosen style into the server
(Apple and Google pass images, per phase) and into the venue's app overlay
(phone, Apple Watch, Wear OS), squeezed to a 256-colour palette.

Needs Chrome or Edge (it takes the pictures, headless; `CHROME_PATH` to
point at another) and Python with Pillow (trims the crest). About 20 s a design.

## What it reads

- `<Venue>/venue.json`: `colours` (`background`, `deep`, `glow`, `text`),
  `tagline` (a year in it, such as 1881, is the Heritage numerals), and an
  optional `card_design` block:

  ```json
  "card_design": {
    "style": "heritage",
    "year": "1881",
    "colours": { "glow": "#C41414" },
    "tiers": { "vice_president": { "label": "Vice President", "metal": "#d9b35e", "ink": "#b8892c" } }
  }
  ```

  `style` is the design the venue uses (empty while choosing); `colours`
  override `venue.json`'s for the card only; `tiers` override or add to the
  Heritage tier metals (`designs.js` DEFAULT_TIERS).
- `<Venue>/brand/crest.png`.

## What it writes

`<Venue>/store/wallet/designs/<design>/`:

| File | Size | Used by |
| --- | --- | --- |
| `apple/strip.png`, `strip@2x.png`, `strip@3x.png` | 375x98 pt (eventTicket) | Apple Wallet pass |
| `google/hero.png` | 1032x336 | Google Wallet hero image |
| `app/banner.png` | 1200x440 | the card in the iPhone and Android app |
| `watch/banner.png` | 410x160 | the Apple Watch app's card |
| `wear/banner.png` | 450x170 | the Wear OS app's card |
| `tiers/<tier>/…` | as above | Heritage only, one set per membership tier |
| `pass-colours.json` | | the pass's background, text and label colours |

Every size is drawn at its own size, not scaled from another, so each is sharp.

## Designs

| Key | Name | Idea |
| --- | --- | --- |
| `floodlights` | Floodlights | night match: valley hills, floodlights, posts, striped pitch (strip and hero); colour styles `red`, `maroon`, `black`, `white` (`FLOOD_STYLES`) |
| `poster` | Matchday poster | full-card illustration for Apple's iOS 27 poster pass and the apps: ball over the posts, floodlight towers, crowd, pitch, confetti; same colour styles |
| `hoops` | Hoops | the kit's hoops in the venue's colours, stitched seam |
| `heritage` | Heritage | black, engraved guilloche linework, founding year; metal per tier |
| `valley` | Valley Dawn | sunrise, layered hills, river, terraced houses |

Each keeps the left side calm, because Wallet writes the points or the
member's name there (Apple: the strip sits behind the primary field). To add a
design, add a function to `designs.js` and an entry to `DESIGNS`.

## Apple and Google rules followed

- Apple (Wallet Developer Guide, "Creating"): eventTicket strip 375x98 pt with
  @2x and @3x; a strip means no background or thumbnail; the Watch shows no
  strip; keep words out of the strip (Wallet draws the fields).
- Google Wallet: hero 1032x336, logo 660x660 shown in a circle, wide logo
  1280x400 (`PontardaweRFC/brand/make_wallet_art.py` makes the logo and wide logo).

## Pontardawe RFC, chosen 2026-12-17

Floodlights, `black` (A3) from sunset to sunrise at the ground and `white`
(A4) by day: `vesopa_server/src/venue_looks.js` `card`,
`src/wallet_daynight.js`. Every edge of every picture is the card's exact
colour, so picture and pass run together.

## Apple's poster pass (iOS 27)

From Apple's documentation (Creating a Poster Generic Pass; Human Interface
Guidelines, Wallet; Creating a pass with Pass Designer), read 2026-12-17:

- `posterGeneric` top-level key; keep another style (`eventTicket` for us) in
  the same pass.json as the fallback for iOS 26 and older.
- Fields: one header field, up to four primary fields, two footer fields, back
  fields; a square QR.
- Images, PNG @2x and @3x: `artwork.png` 358x448 pt (unblurred, a material
  strip covers its foot: keep the bottom calm), `primaryLogo.png` 30 pt high,
  30 to 126 wide, `icon.png` 38x38 pt.
- Every style: no words in pictures; Wallet draws the fields and the barcode.
