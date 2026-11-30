"""Put Vesopa screens onto the supplier photos and write the website images.

compose.py PHOTOS_DIR SHOTS_DIR WEB_PUBLIC_DIR
Writes:
  assets/v2/<hero>.jpg        main photo (1600 px), Vesopa screen on the device
  assets/v2/sm/<hero>.webp    760 px card image
  assets/v2/hw/<sku>-N.webp   800x800 gallery (hero first, then the supplier's photos)
"""
import os, sys
import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

PH, SH, PUB = sys.argv[1:4]
V2 = os.path.join(PUB, 'assets', 'v2')
os.makedirs(os.path.join(V2, 'sm'), exist_ok=True)
os.makedirs(os.path.join(V2, 'hw'), exist_ok=True)


def kiosk_portrait():
    """Vesopa Express's attract screen laid out for a portrait kiosk (from express_1)."""
    src = Image.open(os.path.join(SH, 'express_1.webp')).convert('RGB')
    W, H = 1080, 1920
    out = Image.new('RGB', (W, H), (12, 13, 10))
    food = src.crop((760, 160, 1280, 580)).resize((W, int(W * 420 / 520)), Image.LANCZOS)
    out.paste(food, (0, 330))
    d = ImageDraw.Draw(out)
    logo = src.crop((40, 18, 320, 80)).resize((560, 124), Image.LANCZOS)
    out.paste(logo, (70, 90))
    fb = ImageFont.truetype(r'C:\Windows\Fonts\arialbd.ttf', 96)
    fr = ImageFont.truetype(r'C:\Windows\Fonts\arial.ttf', 44)
    d.text((70, 1110), 'Order here,', font=fb, fill='white')
    d.text((70, 1220), 'skip the queue', font=fb, fill='white')
    d.text((70, 1350), 'Made fresh in our kitchen.', font=fr, fill=(220, 220, 215))
    d.text((70, 1405), 'Pay by card right here.', font=fr, fill=(220, 220, 215))
    d.rounded_rectangle((70, 1580, W - 70, 1740), radius=34, fill=(165, 199, 21))
    ft = ImageFont.truetype(r'C:\Windows\Fonts\arialbd.ttf', 62)
    tw = d.textlength('Touch to start', font=ft)
    d.text(((W - tw) / 2, 1625), 'Touch to start', font=ft, fill=(11, 14, 10))
    tag = src.crop((1110, 670, 1240, 700)).resize((260, 60), Image.LANCZOS)
    out.paste(tag, (W - 330, H - 110))
    return out


def warp(photo, shot, quad):
    img = cv2.imread(photo)
    s = cv2.cvtColor(np.array(shot), cv2.COLOR_RGB2BGR)
    sh, sw = s.shape[:2]
    src = np.float32([[0, 0], [sw, 0], [sw, sh], [0, sh]])
    dst = np.float32(quad)
    M = cv2.getPerspectiveTransform(src, dst)
    h, w = img.shape[:2]
    # Supersample for clean edges.
    k = 3
    Mk = cv2.getPerspectiveTransform(src, dst * k)
    big = cv2.warpPerspective(s, Mk, (w * k, h * k), flags=cv2.INTER_LINEAR)
    mask = cv2.warpPerspective(np.full((sh, sw), 255, np.uint8), Mk, (w * k, h * k))
    big = cv2.resize(big, (w, h), interpolation=cv2.INTER_AREA)
    mask = cv2.resize(mask, (w, h), interpolation=cv2.INTER_AREA).astype(np.float32)[..., None] / 255
    out = img.astype(np.float32) * (1 - mask) + big.astype(np.float32) * mask
    return Image.fromarray(cv2.cvtColor(out.clip(0, 255).astype(np.uint8), cv2.COLOR_BGR2RGB))


def square(im, size=800, pad=0.04):
    im = im.convert('RGB')
    w, h = im.size
    s = int(max(w, h) * (1 + pad * 2))
    bg = Image.new('RGB', (s, s), (255, 255, 255))
    bg.paste(im, ((s - w) // 2, (s - h) // 2))
    return bg.resize((size, size), Image.LANCZOS)


def fit(im, maxw):
    w, h = im.size
    return im.resize((maxw, int(h * maxw / w)), Image.LANCZOS) if w > maxw else im


epos = Image.open(os.path.join(SH, 'Vesopa_EPOS_Home.png')).convert('RGB')
kitchen = Image.open(os.path.join(SH, 'Vespa_Kitchen_Home.png')).convert('RGB')
kiosk = kiosk_portrait()
kiosk.save(os.path.join(os.path.dirname(PH), 'kiosk_portrait.png'))

P = lambda *a: os.path.join(PH, *a)
s = 2000 / 1932
PRODUCTS = [
    # sku, hero name, hero photo, screen, quad (tl,tr,br,bl) or None, gallery photos
    ('WING', 'till-wing', P('Wing 1', 'WING-15.6+11.6-B1.jpg'), epos,
     [(395 * s, 380 * s), (1103 * s, 380 * s), (958 * s, 962 * s), (247 * s, 912 * s)],
     [P('Wing 1', 'WING-15.6+11.6-A2.jpg'), P('Wing 1', 'WING-15.6+11.6-B2.jpg'), P('Wing 1', 'WING-B1.jpg')]),
    ('WING-PLUS', 'till-wing-plus', P('Wing Plus', 'WING PLUS-F1.jpg'), epos,
     [(121, 201), (1784, 201), (1784, 1142), (121, 1142)],
     [P('Wing Plus', n) for n in ('WING PLUS-S1.jpg', 'WING PLUS-B1.jpg', 'WING PLUS-B2.jpg', 'WING PLUS-B3.jpg', 'WING PLUS-S1(1).jpg')]),
    ('KDS-2150', 'kds-2150', P('KDS-2150', 'KDS-2150-F1.jpg'), kitchen,
     [(199, 446), (1296, 446), (1295, 1057), (198, 1059)],
     [P('KDS-2150', n) for n in ('KDS-2150-A2.jpg', 'KDS-2150-B1.jpg', 'KDS-2150-B2.jpg')]),
    ('AIO-1521', 'kiosk-aio-1521', P('AIO-1521', 'AIO-1521-3.jpg'), kiosk,
     [(320, 258), (681, 258), (697, 928), (305, 928)], []),
    ('CP-80303', 'printer-cp-80303', P('CP-80303', 'CP-80303-A1.jpg'), None, None,
     [P('CP-80303', n) for n in ('CP-80303-A2.jpg', 'CP-80303-S2.jpg', 'CP-80303-S4.jpg', 'CP-80303-S5.jpg', 'CP-80303-B1.jpg', 'CP-80303-B2.jpg')]),
    ('CP-80310', 'printer-cp-80310', P('CP-80310', 'CP-80310-S1.jpg'), None, None,
     [P('CP-80310', n) for n in ('CP-80310-A1.jpg', 'CP-80310-F1.jpg', 'CP-80310-S2.jpg', 'CP-80310-A2.jpg', 'CP-80310-B1.jpg')]),
    ('BS-A727', 'scanner-bs-a727', P('BS-A727', 'BS-727-S1.jpg'), None, None,
     [P('BS-A727', n) for n in ('BS-727-A2.jpg', 'BS-727-S3.jpg', 'BS-727-A1.jpg', 'BS-727-B1.jpg', 'BS-727-F1.jpg')]),
]

for sku, hero, photo, shot, quad, gal in PRODUCTS:
    im = warp(photo, shot, quad) if shot is not None else Image.open(photo).convert('RGB')
    big = fit(im, 1600)
    big.save(os.path.join(V2, hero + '.jpg'), quality=88, optimize=True, progressive=True)
    fit(im, 760).save(os.path.join(V2, 'sm', hero + '.webp'), quality=82, method=6)
    for i, g in enumerate([im] + [Image.open(f) for f in gal]):
        square(g).save(os.path.join(V2, 'hw', f'{sku.lower()}-{i + 1}.webp'), quality=82, method=6)
    print(sku, hero, 1 + len(gal), 'photos')
