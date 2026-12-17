#!/usr/bin/env python3
"""The app icon, every size, from the café's own cup photo (assets/brand/cup.webp):
the cup on a white disc on brand red #F51F35 (the website's red, black and white).

  python3 tool/make_icons.py     (from scrumv_express/)

Writes the iOS AppIcon set, Android's launcher icons (square for older phones,
adaptive foreground + red background for Android 8+), and store/icon-512.png
for Google Play.
"""
from pathlib import Path
from PIL import Image, ImageDraw

RED = (0xF5, 0x1F, 0x35)
HERE = Path(__file__).resolve().parents[1]
cup = Image.open(HERE / "assets/brand/cup.webp").convert("RGBA")
cup = cup.crop(cup.getbbox())


def art(size, disc, cupw, bg=True):
    S = size * 4
    base = Image.new("RGBA", (S, S), (RED + (255,)) if bg else (0, 0, 0, 0))
    r, cx = int(S * disc / 2), S // 2
    ImageDraw.Draw(base).ellipse([cx - r, cx - r, cx + r, cx + r], fill=(255, 255, 255, 255))
    w = int(S * cupw)
    h = int(cup.height * w / cup.width)
    base.alpha_composite(cup.resize((w, h), Image.LANCZOS), ((S - w) // 2, (S - h) // 2))
    return base.resize((size, size), Image.LANCZOS)


# iOS: no transparency allowed in App Store icons.
ios = HERE / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for f in ios.glob("Icon-App-*.png"):
    pt, scale = f.stem.replace("Icon-App-", "").split("@")
    px = round(float(pt.split("x")[0]) * int(scale[0]))
    art(px, 0.84, 0.66).convert("RGB").save(f)

# Android: square legacy icons, plus the adaptive icon (108dp canvas, only the
# middle 66dp is always shown, so the disc sits inside that).
res = HERE / "android/app/src/main/res"
for d, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    art(px, 0.84, 0.66).convert("RGB").save(res / f"mipmap-{d}/ic_launcher.png")
    fg = int(px * 108 / 48)
    art(fg, 0.60, 0.47, bg=False).save(res / f"mipmap-{d}/ic_launcher_foreground.png")
(res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
(res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background" />\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
    '</adaptive-icon>\n')
(res / "values/ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    '    <color name="ic_launcher_background">#F51F35</color>\n</resources>\n')

store = HERE / "store"
store.mkdir(exist_ok=True)
art(512, 0.84, 0.66).convert("RGB").save(store / "icon-512.png")
print("icons written")
