#!/usr/bin/env python3
"""The app icon, every size, from the owner's Vesopa Drop logo (2026-12-20):
the black delivery scooter with the Vesopa V on its box
(store/logo-scooter.png), on the lime-to-black glow of the owner's app icon
(store/logo-app-icon.png).

The owner's app icon has rounded corners and a transparent outside; the App
Store refuses transparency and both stores round the corners themselves, so
the icon is rebuilt here square and full-bleed, with the same scooter on the
same glow.

  python3 tool/make_icons.py     (from vesopa_drop/)
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parents[1]
scooter = Image.open(HERE / "store/logo-scooter.png").convert("RGBA")

# The scooter's ground shadow is mid grey for a white page; on the dark
# icon it is drawn darker, as in the owner's own icon.
px = scooter.load()
for y in range(int(scooter.height * 0.78), scooter.height):
    for x in range(scooter.width):
        r, g, b, a = px[x, y]
        if a and abs(r - g) < 6 and abs(g - b) < 6 and 100 < r < 160:
            px[x, y] = (0, 0, 0, int(a * 0.55))


def ground(size):
    """Black, lit from the middle with Vesopa Lime, like the owner's icon."""
    S = size
    img = Image.new("RGB", (S, S), (6, 6, 5))
    glow = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(glow)
    d.ellipse((S * 0.08, S * 0.02, S * 0.92, S * 0.86), fill=255)
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.16))
    lime = Image.new("RGB", (S, S), (72, 88, 18))
    img = Image.composite(lime, img, glow.point(lambda v: int(v * 0.85)))
    top = Image.linear_gradient("L").resize((S, S)).point(lambda v: int((255 - v) * 0.16))
    img = Image.composite(Image.new("RGB", (S, S), (70, 70, 62)), img, top)
    return img


def art(size, scale):
    S = size * 2
    base = ground(S).convert("RGBA")
    w = int(S * scale)
    s = scooter.resize((w, w), Image.LANCZOS)
    base.alpha_composite(s, ((S - w) // 2, int((S - w) / 2 + S * 0.01)))
    return base.convert("RGB").resize((size, size), Image.LANCZOS)


def foreground(size, scale):
    S = size * 2
    base = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    w = int(S * scale)
    base.alpha_composite(scooter.resize((w, w), Image.LANCZOS), ((S - w) // 2, (S - w) // 2))
    return base.resize((size, size), Image.LANCZOS)


SCALE = 0.96  # the scooter fills the icon as in the owner's, with a hair of room at the edges

ios = HERE / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for f in ios.glob("Icon-App-*.png"):
    pt, scale = f.stem.replace("Icon-App-", "").split("@")
    art(round(float(pt.split("x")[0]) * int(scale[0])), SCALE).save(f)

res = HERE / "android/app/src/main/res"
for d, n in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    art(n, SCALE).save(res / f"mipmap-{d}/ic_launcher.png")
    fg = int(n * 108 / 48)
    # Adaptive icon: only the middle 66 of 108 dp always shows.
    foreground(fg, 0.66).save(res / f"mipmap-{d}/ic_launcher_foreground.png")
    ground(fg).save(res / f"mipmap-{d}/ic_launcher_background.png")
(res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
(res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@mipmap/ic_launcher_background" />\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
    '</adaptive-icon>\n')

art(1024, SCALE).save(HERE / "store/icon-1024.png")
art(512, SCALE).save(HERE / "store/icon-512.png")
print("icons written")
