# Vesopa Play brand assets

Official marks only, used as their owners' guidelines say. Do not edit,
recolour, crop or redraw them.

| File | Source |
| --- | --- |
| `spotify-logo-{green,black,white}.svg` | Spotify full logo, from https://developer.spotify.com/images/guidelines/design/2024-spotify-full-logo.zip (Design Guidelines, https://developer.spotify.com/documentation/design), downloaded 2026-12-19 |
| `spotify-logo-white.png` | The same white logo at 858 px, from Spotify's own PNG in that zip: an Echo cannot draw an svg |
| `spotify-icon-{green,black,white}.svg` | Spotify icon, from https://developer.spotify.com/images/guidelines/design/2024-spotify-logo-icon.zip |
| `apple-music-badge.svg` | Apple's "Listen on Apple Music" badge, https://toolbox.marketingtools.apple.com/api/assets/featured-content/music/badges/badge-2/en-us.svg (Apple Services Marketing Tools), downloaded 2026-12-19 |
| `apple-music-icon.svg` | Apple Music icon, https://toolbox.marketingtools.apple.com/api/assets/featured-content/music/badges/badge-1/en-us.svg; EPOS uses a 256 px PNG render of it |
| `alexa-logo.png` | Amazon's Alexa logo, supplied by the owner 2026-12-22; shown unaltered, on white |
| `home/*.webp`, `home/*.mp4`, `home/og.jpg` | The home page's photographs and films: see below |
| `films.js` | Plays a film only while it is seen |
| `reader.js` | Fetches the Vesopa Reader's 3D when its button is pressed |
| `brand/go-icon.svg`, `brand/go-icon-256.png` | Vesopa Go's own icon, from `vesopa_go/store/icon-1024.png` |

Spotify rules in short: green logo only on black or white; otherwise black on
light, white on dark. Full logo at least 70 px wide, icon at least 21 px;
clear space half the icon's height. Artwork unchanged with 4 px corners
(8 px on large screens), nothing on top of it. Link back with "PLAY ON
SPOTIFY" / "OPEN SPOTIFY".

Apple Music rules in short: write "Apple Music" in full; the badge at least
30 px high (12 px in lists), clear space a tenth of its height, below or right
of the content, linking to Apple Music; one Apple Music badge per screen.

## home/: the home page's photographs (2026-12-22)

AI-generated with Gemini (`tool/gemini_image.py`, model gemini-3-pro-image):
rooms that do not exist, with no people, brands or lettering, and every device's
screen left black. What the screens show is real and was put in afterwards:

| File | Generated | Real, added |
| --- | --- | --- |
| `hero*.webp`, `og.jpg` | Cafe counter, small display, Welsh cakes, daffodils | The Echo's Customer Display with a bill |
| `glass-orders.webp`, `glass-song.webp` | The same display, cut out | The Echo's Kitchen Display and Now playing |
| `kitchen.webp` | Pub kitchen and pass, wall TV | The Kitchen Display on a TV |
| `customer.webp` | Collection counter, wall TV | The Customer Display on a TV |
| `bar.webp`, `bell.webp` | Pub bar with a speaker; round speaker by a pass | Nothing |

The Echo screens are `src/play_alexa_screens.js` drawn by
`alexa/vesopa-play/store/stage.html`; the TV ones are
`vesopa_go/web/site/app/cast/google/index.html`, both with example orders. When
those screens change their look, make these again. Never let a picture tool draw
a screen: it invents an app that does not exist.

### The films (2026-12-23)

`home/*.mp4` are the same photographs, moving: `python tools/play_films/make.py
<folder of the photographs>` writes them all and the stills they start from
(but not `hero*.webp`). The screens are the same real ones, stepped through: an
order arrives, is rushed and is cleared; a bill is rung up and paid; a number
becomes ready. The steam, the fire, the leaves, the daylight and the speaker's
light are worked out from the photograph itself; no video tool was used.

A film lies over its own first frame, has no sound track, and is played by
`films.js` only while it is on screen in a tab that is showing. After making
them again raise `V` in `src/play_home.js`.

### The Vesopa Reader (2026-12-23)

`home/reader.webp`, `home/reader.mp4` and `home/reader-3d.js` ("Turn it in 3D")
are made by `tools/play_films/reader/` (`build.mjs`, then `reader.py`). The oak
counter with the coffee is generated, with nothing on it; the reader is its real
3D design, lit from where the lamp in the photograph is. The design folder is
not in this public repository, and what is inside the case is cut out of the 3D
file. The reader is a design still being developed: the page says so, and it
must until one can be bought. three.js 0.170: MIT licence.

## Vesopa Play's logo

"Light running round", chosen by the owner 2026-12-23. All of it, icons, animation
and the sign-in page's copy, is drawn by `tools/make_play_logo.py`: change it
there, never by hand, and raise the `?v=` in `src/play_site.js` and
`brand/play.webmanifest`. `logo-animated.svg` draws itself once;
`logo-playing.svg` goes round and is for something playing or loading. The
pictures shared links show (`home/og*.jpg`) come from `tools/make_play_og.py`.
