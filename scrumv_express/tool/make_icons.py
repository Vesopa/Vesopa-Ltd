#!/usr/bin/env python3
"""The app icon, every size, from the café's own logo (owner, 2026-12-20:
"Use these logo for the app just the cup icon no text"): the cup and rugby-ball
bean from Scrum_V_Logo.PDF page 1, cut out as store/logo-cup.png, centred on
white.

  python3 tool/make_icons.py     (from scrumv_express/)

Writes the iOS AppIcon set, Android's launcher icons (square for older phones,
adaptive foreground + white background for Android 8+), and store/icon-512.png.
"""
from pathlib import Path
from PIL import Image

WHITE = (255, 255, 255)
HERE = Path(__file__).resolve().parents[1]
cup = Image.open(HERE / "store/logo-cup.png").convert("RGB")


def art(size, cupw, bg=True):
    """The cup, cupw of the icon's width, centred on white (the logo's own
    white, so no transparency is needed anywhere)."""
    S = size * 4
    base = Image.new("RGB", (S, S), WHITE)
    w = int(S * cupw)
    h = int(cup.height * w / cup.width)
    base.paste(cup.resize((w, h), Image.LANCZOS), ((S - w) // 2, (S - h) // 2))
    return base.resize((size, size), Image.LANCZOS)


# iOS: no transparency allowed in App Store icons.
ios = HERE / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for f in ios.glob("Icon-App-*.png"):
    pt, scale = f.stem.replace("Icon-App-", "").split("@")
    px = round(float(pt.split("x")[0]) * int(scale[0]))
    art(px, 0.74).save(f)

# Android: square legacy icons, plus the adaptive icon (108dp canvas, only the
# middle 66dp is always shown, so the cup sits inside that).
res = HERE / "android/app/src/main/res"
for d, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
    art(px, 0.74).save(res / f"mipmap-{d}/ic_launcher.png")
    fg = int(px * 108 / 48)
    art(fg, 0.50).save(res / f"mipmap-{d}/ic_launcher_foreground.png")
(res / "mipmap-anydpi-v26").mkdir(exist_ok=True)
(res / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background" />\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
    '</adaptive-icon>\n')
(res / "values/ic_launcher_background.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    '    <color name="ic_launcher_background">#FFFFFF</color>\n</resources>\n')

store = HERE / "store"
store.mkdir(exist_ok=True)
art(512, 0.74).save(store / "icon-512.png")
print("icons written")
