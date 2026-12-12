"""Assets for the online installers (installer/online, 2026-12-11).

    python -I tool/make_online_installer_assets.py

- wordmark.png: the Vesopa wordmark for a dark background (brand_assets PNG
  Transparent, Vesopa_Logo-04: white letters, lime on the V), no app icon,
  cropped to the letters, 720 px wide.
- Archivo-Regular.ttf, Archivo-Bold.ttf: static cuts of the brand's variable
  Archivo (OFL), because GDI+ draws a variable font only at its default.
"""
import pathlib
import shutil

from fontTools.ttLib import TTFont
from fontTools.varLib import instancer
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "installer" / "online" / "assets"


def wordmark():
    im = Image.open(ROOT / "brand_assets" / "PNG Transparent" / "Vesopa_Logo-04-01.png").convert("RGBA")
    box = im.getchannel("A").point(lambda a: 255 if a > 8 else 0).getbbox()
    im = im.crop(box)
    w = 720
    im = im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
    im.save(OUT / "wordmark.png", optimize=True)
    print("wordmark.png", im.size)


def fonts():
    src = ROOT / "brand_assets" / "Fonts" / "Archivo" / "Archivo[wdth,wght].ttf"
    for name, weight in (("Regular", 400), ("Bold", 700)):
        f = TTFont(src)
        inst = instancer.instantiateVariableFont(f, {"wght": weight, "wdth": 100}, updateFontNames=True)
        # One family for both cuts, so GDI+ picks Bold by style.
        for rec in inst["name"].names:
            if rec.nameID in (1, 16):
                rec.string = "Archivo"
            elif rec.nameID in (2, 17):
                rec.string = name
            elif rec.nameID == 4:
                rec.string = f"Archivo {name}"
            elif rec.nameID == 6:
                rec.string = f"Archivo-{name}"
        inst["OS/2"].usWeightClass = weight
        inst["OS/2"].fsSelection = (inst["OS/2"].fsSelection & ~0b1100001) | (0b100000 if weight == 700 else 0b1000000)
        inst["head"].macStyle = 1 if weight == 700 else 0
        out = OUT / f"Archivo-{name}.ttf"
        inst.save(out)
        print(out.name, out.stat().st_size)
    shutil.copy(ROOT / "brand_assets" / "Fonts" / "Archivo" / "OFL.txt", OUT / "Archivo-OFL.txt")


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    wordmark()
    fonts()
