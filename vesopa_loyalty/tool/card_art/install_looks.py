"""Copy a venue's chosen card art into the server, one set per phase.

    python -I vesopa_loyalty/tool/card_art/install_looks.py PontardaweRFC pontardawe-rfc night=black day=white

Reads what render.js drew in <Venue>/store/wallet/designs/ (run it first for
the `floodlights` and `poster` designs) and writes, for each phase:

  vesopa_server/assets/wallet/looks/<slug>/<phase>/     Apple pass images
    strip.png @2x          the eventTicket strip (iOS 26 and older)
    artwork.png @2x @3x    the poster artwork (iOS 27 posterGeneric)
    primaryLogo.png @2x @3x, logo.png @2x, icon.png @2x @3x
  vesopa_server/public/assets/venues/<slug>/<phase>/    Google Wallet images
    wallet-hero.png, wallet-logo.png, wallet-banner.png, wallet-poster.png (Google's tall hero for the Generic poster card), wallet-howto.png (Google's image module: scan or tap)
  <Venue>/overlay/...                                    the app's own card
    assets/venue/card_<phase>.png                        phone (Flutter)
    ios/VesopaWatch/Assets.xcassets/Card<Phase>.imageset Apple Watch
    android/wear/src/main/res/drawable-nodpi/card_<phase>.png  Wear OS

A phase is when that look shows: `night` (sunset to sunrise at the venue) or
`day`, or `always` for a venue with one look. The server picks the phase
(src/venue_looks.js `card`, src/wallet_daynight.js).

Pass images are squeezed to a 256-colour palette: a .pkpass is downloaded at
a bar over mobile data, and these are flat drawings, so nobody sees the
difference but the download is a third of the size.
"""
import pathlib
import shutil
import sys

from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[3]


def squeeze(src, dst):
    dst.parent.mkdir(parents=True, exist_ok=True)
    im = Image.open(src).convert("RGBA")
    if im.getextrema()[3][0] == 255:
        # Opaque: a palette with dithering keeps the gradients smooth.
        out = im.convert("RGB").quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.FLOYDSTEINBERG)
    else:
        out = im.quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.FLOYDSTEINBERG)
    out.save(dst, optimize=True)


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    venue, slug, pairs = sys.argv[1], sys.argv[2], sys.argv[3:]
    designs = ROOT / venue / "store" / "wallet" / "designs"
    for pair in pairs:
        phase, style = pair.split("=", 1)
        flood = designs / "floodlights" / style
        poster = designs / "poster" / style
        wide = designs / "posterwide" / style
        howto = designs / "howto" / style
        for d in (flood, poster, wide, howto):
            if not d.is_dir():
                sys.exit(f"missing {d}: run render.js for floodlights, poster, posterwide and howto first")
        apple = ROOT / "vesopa_server" / "assets" / "wallet" / "looks" / slug / phase
        google = ROOT / "vesopa_server" / "public" / "assets" / "venues" / slug / phase
        overlay = ROOT / venue / "overlay"
        imageset = overlay / "ios" / "VesopaWatch" / "Assets.xcassets" / f"Card{phase.capitalize()}.imageset"
        jobs = [
            (flood / "apple" / "strip.png", apple / "strip.png"),
            (flood / "apple" / "strip@2x.png", apple / "strip@2x.png"),
            (poster / "apple" / "artwork.png", apple / "artwork.png"),
            (poster / "apple" / "artwork@2x.png", apple / "artwork@2x.png"),
            (poster / "apple" / "artwork@3x.png", apple / "artwork@3x.png"),
        ]
        for n in ("", "@2x", "@3x"):
            jobs.append((poster / "apple" / f"primaryLogo{n}.png", apple / f"primaryLogo{n}.png"))
            jobs.append((poster / "apple" / f"icon{n}.png", apple / f"icon{n}.png"))
        for n in ("", "@2x"):
            jobs.append((poster / "apple" / f"logo{n}.png", apple / f"logo{n}.png"))
        jobs += [
            (flood / "google" / "hero.png", google / "wallet-hero.png"),
            (flood / "google" / "logo.png", google / "wallet-logo.png"),
            (flood / "google" / "banner.png", google / "wallet-banner.png"),
            (wide / "google" / "hero-poster.png", google / "wallet-poster.png"),
            (howto / "google" / "howto.png", google / "wallet-howto.png"),
            (poster / "app" / "poster.png", overlay / "assets" / "venue" / f"card_{phase}.png"),
            (poster / "watch" / "poster.png", imageset / "card.png"),
            (poster / "wear" / "poster.png", overlay / "android" / "wear" / "src" / "main" / "res" / "drawable-nodpi" / f"card_{phase}.png"),
        ]
        for src, dst in jobs:
            squeeze(src, dst)
            print(f"{dst.relative_to(ROOT)}  {dst.stat().st_size // 1024} KB")
        shutil.copyfile(poster / "pass-colours.json", apple / "pass-colours.json")
        (imageset / "Contents.json").write_text(
            '{\n  "images" : [ { "filename" : "card.png", "idiom" : "universal" } ],\n'
            '  "info" : { "author" : "xcode", "version" : 1 }\n}\n', encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
