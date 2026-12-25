# vesopa.com

The home page of vesopa.com: ten seconds of Merry Christmas, then the year in ten
short filmed scenes, each with a button to what it shows (owner, 2026-12-24).
Plain files in `site/`; nothing runs on the server.

- **Only the home page.** Every other address on vesopa.com still goes to
  vesopa.co.uk and on to vesopasoftware.com, set in the Cloud panel. One nginx
  file, `nginx.ssl.conf_0vesopa_show`, answers the page and its files before that
  redirect. The passkey files under `/.well-known/` have a file of their own
  (`tool/deploy_pontardawe_app.py`) and are not touched.
- **Put it up:** `python tool/deploy_vesopa_com.py live`. **Take it down:** `... off`,
  and the home page redirects again as before. `... check` says what is there.
- **Links to it say `https://vesopa.com/?2026`.** The old redirect was a permanent
  one, which browsers remember for `https://vesopa.com/` itself.
- **The film** (`site/film/`): scenes filmed with Gemini, staged, with nobody real in
  them; the screens are our own apps, rendered from their code with Pontardawe RFC's
  menu and made-up customers, put on the devices afterwards. `r1`...`r10` in two
  sizes, a still, and a small still.
- `site/opening.js` is a copy of `shared/season/opening.js`.
- **Sound** (2026-12-25): no sound from the filmed scenes at all. A close British voice
  (Gemini TTS, Achernar) read a sentence at a time, one composed score (Lyria, in C) that
  steps back under it, and a few small bells and taps in the same key, on the frame of
  each press (`tool/taps.json`). `tool/xfilm.py` makes the pieces the page plays and the
  whole; `show.js` holds the voice to the film and lets the music set the pace.
- **Words:** `SAY` in `show.js` is what the voice says and when, so the words come up as
  they are spoken. The film in one piece has the same words drawn in
  (`tool/card.html`, `open.html`, `cards.js`, `opens.js`, `film2.py`).
