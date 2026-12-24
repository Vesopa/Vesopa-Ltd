"""Pontardawe RFC's Google Wallet artwork, from the club's own crest.

    python -I PontardaweRFC/brand/make_wallet_art.py

Owner, 2026-12-12: members got "Error adding Membership card" because Google
would not create the card's class without a programme logo ("LoyaltyClass
cannot be created without a program logo"). Like Loughor RFC's
(LoughorRFC/brand/make_wallet_art.py), but only the crest is the club's: no
scenery is drawn, and the crest itself is never redrawn.

Into vesopa_server/public/assets/venues/pontardawe-rfc/ (public HTTPS, for
Google to fetch; venue_looks.js `google`):
  wallet-logo.png      660x660  the crest on white; Google masks it to a circle
  wallet-hero.png      1032x336 club reds, the crest, the name
  wallet-wordmark.png  1280x400 the crest and "Pontardawe RFC", transparent
  wallet-banner.png    1860x620 the members' card banner (image module)

Apple's card already has its own art (vesopa_server/assets/wallet/looks/
pontardawe-rfc/), which this does not touch. Lettering: the club website's
Oswald (OFL).
"""
import math
import pathlib

from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]
GOOGLE = ROOT / "vesopa_server" / "public" / "assets" / "venues" / "pontardawe-rfc"
FONTS = ROOT / "PontardaweRFC" / "website" / "src" / "fonts"
# venue_looks.js: club #8F0000, deep #3F0000, glow #C41414
DEEP, CLUB, GLOW = (63, 0, 0), (143, 0, 0), (196, 20, 20)
INK = (255, 255, 255)
SOFT = (244, 199, 199)  # the card's label colour (wallet.js hex_label)


def font(name, size):
    return ImageFont.truetype(str(FONTS / name), size)


def fit(img, size):
    c = img.copy()
    c.thumbnail((size, size), Image.LANCZOS)
    return c


def reds(w, h, glow_at=(0.78, 0.45)):
    """Deep red going to the club red, with a soft glow behind the crest and
    fine diagonal lines, like the members' app; drawn large, then brought
    down for clean edges."""
    S = 2
    W, H = w * S, h * S
    img = Image.new("RGB", (W, H))
    px = img.load()
    gx, gy = glow_at[0] * W, glow_at[1] * H
    reach = math.hypot(W, H) * 0.55
    for y in range(H):
        for x in range(W):
            t = x / W * 0.65 + y / H * 0.35
            c = [DEEP[i] * (1 - t) + CLUB[i] * t for i in range(3)]
            g = max(0.0, 1 - math.hypot(x - gx, y - gy) / reach) ** 2 * 0.55
            c = [c[i] * (1 - g) + GLOW[i] * g for i in range(3)]
            px[x, y] = tuple(int(v) for v in c)
    img = img.convert("RGBA")
    lines = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(lines)
    step = 28 * S
    for k in range(-H, W, step):
        d.line((k, H, k + H, 0), fill=(255, 255, 255, 10), width=2 * S)
    img.alpha_composite(lines)
    return img, S


def place_crest(img, crest, height, center, S):
    c = fit(crest, height)
    x, y = int(center[0] - c.width / 2), int(center[1] - c.height / 2)
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    s = Image.new("RGBA", c.size, (0, 0, 0, 0))
    s.putalpha(c.split()[3].point(lambda v: int(v * 0.5)))
    shadow.alpha_composite(s, (x + 3 * S, y + 6 * S))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(8 * S)))
    img.alpha_composite(c, (x, y))


def main():
    crest = Image.open(HERE / "crest.png").convert("RGBA")
    crest = crest.crop(crest.getbbox())
    GOOGLE.mkdir(parents=True, exist_ok=True)

    # Logo: Google shows it in a circle on the card, so the whole crest sits
    # well inside the circle, on white for contrast on the club red.
    logo = Image.new("RGBA", (660, 660), (255, 255, 255, 255))
    c = fit(crest, 470)
    logo.alpha_composite(c, ((660 - c.width) // 2, (660 - c.height) // 2))
    logo.convert("RGB").save(GOOGLE / "wallet-logo.png", optimize=True)

    # Hero: the strip along the foot of the card.
    w, h = 1032, 336
    img, S = reds(w, h, glow_at=(0.82, 0.5))
    place_crest(img, crest, int(h * S * 0.78), (img.width * 0.84, img.height * 0.5), S)
    d = ImageDraw.Draw(img)
    d.text((56 * S, img.height * 0.40), "PONTARDAWE RFC", font=font("Oswald-Bold.ttf", 64 * S), fill=INK, anchor="lm")
    d.text((58 * S, img.height * 0.66), "MEMBERS", font=font("Oswald-Medium.ttf", 34 * S), fill=SOFT, anchor="lm")
    img.resize((w, h), Image.LANCZOS).convert("RGB").save(GOOGLE / "wallet-hero.png", optimize=True)

    # Wide logo: crest and name on nothing (the card's own red behind it).
    wm = Image.new("RGBA", (1280, 400), (0, 0, 0, 0))
    c = fit(crest, 340)
    wm.alpha_composite(c, (24, (400 - c.height) // 2))
    # The name as large as fits beside the crest.
    room = 1280 - (24 + c.width + 36) - 24
    size = 150
    while size > 60 and font("Oswald-Bold.ttf", size).getlength("Pontardawe RFC") > room:
        size -= 4
    ImageDraw.Draw(wm).text((24 + c.width + 36, 200), "Pontardawe RFC", font=font("Oswald-Bold.ttf", size), fill=INK, anchor="lm")
    wm.save(GOOGLE / "wallet-wordmark.png", optimize=True)

    # Banner (image module on the card's back).
    w, h = 1860, 620
    img, S = reds(w, h, glow_at=(0.22, 0.5))
    place_crest(img, crest, int(h * S * 0.74), (img.width * 0.2, img.height * 0.5), S)
    d = ImageDraw.Draw(img)
    x0 = img.width * 0.38
    d.text((x0, img.height * 0.36), "PONTARDAWE RFC", font=font("Oswald-Bold.ttf", 118 * S), fill=INK, anchor="lm")
    d.text((x0 + 4 * S, img.height * 0.58), "MEMBERS' CARD", font=font("Oswald-Medium.ttf", 60 * S), fill=SOFT, anchor="lm")
    d.text((x0 + 4 * S, img.height * 0.74), "Ynysderw Road, Pontardawe", font=font("Oswald-Medium.ttf", 40 * S), fill=(255, 255, 255, 200), anchor="lm")
    img.resize((w, h), Image.LANCZOS).convert("RGB").save(GOOGLE / "wallet-banner.png", optimize=True)
    for f in ("wallet-logo.png", "wallet-hero.png", "wallet-wordmark.png", "wallet-banner.png"):
        p = GOOGLE / f
        print(f, Image.open(p).size, p.stat().st_size)


if __name__ == "__main__":
    main()
