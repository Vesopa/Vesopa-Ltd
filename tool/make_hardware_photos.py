"""Every product photo from the supplier's zip, made Vesopa: real Vesopa app screens on every
screen, the Vesopa logo on the device body, and the supplier's marketing pictures redrawn in
Vesopa's own style. Writes the website images and updates the photo counts in
vesopa_web/src/hardware-products.json.

    python -I tool/make_hardware_photos.py PHOTOS_DIR

PHOTOS_DIR is "Product Photos.zip" unzipped (one folder per product).
Writes, under vesopa_web/public/assets/v2:
  <hero>.jpg              main photo (1600 px)
  sm/<hero>.webp          760 px card image
  hw/<sku>-N.webp         1200 x 1200 gallery, main photo first
  icons/<name>.png        Vesopa venue icons (also used by the spec sheets and brochure)
"""
import glob
import json
import os
import re
import sys

import cv2
import numpy as np
import pymupdf
import segno
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PH = sys.argv[1]
SH = os.path.join(ROOT, 'vesopasoftware', 'site', 'assets', 'screenshots')
WEB = os.path.join(ROOT, 'vesopa_web')
V2 = os.path.join(WEB, 'public', 'assets', 'v2')
FONT = os.path.join(ROOT, 'tool', 'fonts', 'Archivo.ttf')
for d in ('sm', 'hw', 'icons'):
    os.makedirs(os.path.join(V2, d), exist_ok=True)

INK, LIME, OLIVE, CREAM = (11, 14, 10), (165, 199, 21), (94, 122, 14), (242, 239, 230)
INKH, LIMEH = '#0B0E0A', '#A5C715'


def font(size, weight=700, width=100):
    f = ImageFont.truetype(FONT, size)
    f.set_variation_by_axes([weight, width])
    return f


def P(*a):
    return os.path.join(PH, *a)


# ---------- Vesopa screens ----------
def shot(name):
    return Image.open(os.path.join(SH, name)).convert('RGB')


EPOS = shot('Vesopa_EPOS_Home.png')
PAY = shot('Vesopa_EPOS_Payment_Screen.png')
DISPLAY = shot('Vesopa_Display_Home.png')
KITCHEN = shot('Vespa_Kitchen_Home.png')


def kiosk_portrait():
    """Vesopa Express's welcome screen laid out for a portrait kiosk (from express_1)."""
    src = shot('express_1.webp')
    W, H = 1080, 1920
    out = Image.new('RGB', (W, H), INK)
    food = src.crop((760, 160, 1280, 580)).resize((W, int(W * 420 / 520)), Image.LANCZOS)
    out.paste(food, (0, 330))
    d = ImageDraw.Draw(out)
    logo = Image.open(os.path.join(V2, 'logo-on-dark.png')).convert('RGBA')
    logo = logo.resize((560, int(560 * logo.height / logo.width)), Image.LANCZOS)
    out.paste(logo, (70, 120), logo)
    d.text((70, 1110), 'Order here,', font=font(96, 800), fill='white')
    d.text((70, 1220), 'skip the queue', font=font(96, 800), fill='white')
    d.text((70, 1350), 'Made fresh in our kitchen.', font=font(44, 400), fill=(220, 220, 215))
    d.text((70, 1405), 'Pay by card right here.', font=font(44, 400), fill=(220, 220, 215))
    d.rounded_rectangle((70, 1580, W - 70, 1740), radius=34, fill=LIME)
    ft = font(62, 800)
    tw = d.textlength('Touch to start', font=ft)
    d.text(((W - tw) / 2, 1622), 'Touch to start', font=ft, fill=INK)
    return out


def kiosk_menu():
    """Vesopa Express's menu (express_2) as a portrait kiosk screen: categories, dishes, basket bar."""
    src = shot('express_2.webp')
    W, H = 1080, 1920
    out = Image.new('RGB', (W, H), (247, 246, 240))
    head = src.crop((0, 0, 1280, 60)).resize((W, int(W * 60 / 1280)), Image.LANCZOS)
    out.paste(head, (0, 0))
    grid = src.crop((150, 20, 1110, 560))
    gw = W
    grid = grid.resize((gw, int(gw * grid.height / grid.width)), Image.LANCZOS)
    out.paste(grid, (0, 90))
    cats = src.crop((0, 60, 150, 720)).resize((300, 1320), Image.LANCZOS)
    out.paste(cats.crop((0, 0, 300, 640)).resize((180, 384)).rotate(0), (0, 1240))
    d = ImageDraw.Draw(out)
    d.rounded_rectangle((60, 1740, W - 60, 1860), radius=30, fill=LIME)
    ft = font(50, 800)
    t = 'Review order'
    d.text(((W - d.textlength(t, font=ft)) / 2, 1772), t, font=ft, fill=INK)
    d.text((220, 1300), 'Tap a dish to add it.', font=font(46, 600), fill=INK)
    d.text((220, 1370), 'Meals, sides and drinks,', font=font(40, 400), fill=(60, 60, 55))
    d.text((220, 1420), 'with allergens on every item.', font=font(40, 400), fill=(60, 60, 55))
    return out


KIOSK = kiosk_portrait()
KIOSK_MENU = kiosk_menu()


# ---------- compositing ----------
def warp_onto(base, overlay_rgba, quad, opacity=1.0, blur=0.0):
    """Perspective-warp an RGBA overlay onto base (RGB PIL) at quad (tl, tr, br, bl)."""
    img = cv2.cvtColor(np.array(base), cv2.COLOR_RGB2BGR).astype(np.float32)
    ov = np.array(overlay_rgba.convert('RGBA'))
    sh, sw = ov.shape[:2]
    h, w = img.shape[:2]
    k = 3  # supersample for clean edges
    src = np.float32([[0, 0], [sw, 0], [sw, sh], [0, sh]])
    M = cv2.getPerspectiveTransform(src, np.float32(quad) * k)
    rgb = cv2.warpPerspective(cv2.cvtColor(ov[..., :3], cv2.COLOR_RGB2BGR), M, (w * k, h * k), flags=cv2.INTER_LINEAR)
    a = cv2.warpPerspective(ov[..., 3], M, (w * k, h * k), flags=cv2.INTER_LINEAR)
    rgb = cv2.resize(rgb, (w, h), interpolation=cv2.INTER_AREA).astype(np.float32)
    a = cv2.resize(a, (w, h), interpolation=cv2.INTER_AREA).astype(np.float32) / 255 * opacity
    if blur:
        a = cv2.GaussianBlur(a, (0, 0), blur)
        rgb = cv2.GaussianBlur(rgb, (0, 0), blur)
    a = a[..., None]
    out = img * (1 - a) + rgb * a
    return Image.fromarray(cv2.cvtColor(out.clip(0, 255).astype(np.uint8), cv2.COLOR_BGR2RGB))


def screen(base, scr, quad):
    """A Vesopa screen on the device, with a faint glass sheen so it sits in the photo."""
    s = scr.convert('RGBA')
    w, h = s.size
    sheen = Image.new('L', (w, h), 0)
    sd = ImageDraw.Draw(sheen)
    sd.polygon([(0, 0), (w * 0.55, 0), (w * 0.25, h), (0, h)], fill=16)
    sheen = sheen.filter(ImageFilter.GaussianBlur(w / 40))
    white = Image.new('RGBA', (w, h), (255, 255, 255, 0))
    white.putalpha(sheen)
    s = Image.alpha_composite(s, white)
    return warp_onto(base, s, quad)


LOGO_LIGHT = Image.open(os.path.join(V2, 'logo-on-dark.png')).convert('RGBA')
LOGO_DARK = Image.open(os.path.join(V2, 'logo.png')).convert('RGBA')


def logo(base, quad, dark=False, opacity=0.85, clear=None):
    """The Vesopa logo printed on the device body. clear: a box (x0,y0,x1,y1) to wipe first (a maker's mark)."""
    if clear:
        img = cv2.cvtColor(np.array(base), cv2.COLOR_RGB2BGR)
        m = np.zeros(img.shape[:2], np.uint8)
        m[clear[1]:clear[3], clear[0]:clear[2]] = 255
        img = cv2.inpaint(img, m, 9, cv2.INPAINT_TELEA)
        base = Image.fromarray(cv2.cvtColor(img, cv2.COLOR_BGR2RGB))
    return warp_onto(base, LOGO_DARK if dark else LOGO_LIGHT, quad, opacity=opacity, blur=0.4)


# ---------- Vesopa icons (venues), drawn from simple vector outlines ----------
ICONS = {
    'pub': '<path d="M16 10h22v6c0 6-2 8-2 14v20H18V30c0-6-2-8-2-14z"/><path d="M38 20h4a4 4 0 0 1 4 4v8a4 4 0 0 1-4 4h-4"/><path d="M16 16h22"/>',
    'restaurant': '<path d="M18 8v14a4 4 0 0 0 8 0V8M22 8v42"/><path d="M40 8c-5 4-6 12-6 18h6v24"/>',
    'cafe': '<path d="M10 22h30v10a12 12 0 0 1-12 12h-6a12 12 0 0 1-12-12z"/><path d="M40 26h3a5 5 0 0 1 0 10h-4"/><path d="M18 8c-2 3 2 5 0 8M26 8c-2 3 2 5 0 8M34 8c-2 3 2 5 0 8"/><path d="M8 50h36"/>',
    'takeaway': '<path d="M12 18h32l-3 32H15z"/><path d="M20 18v-4a8 8 0 0 1 16 0v4"/>',
    'retail': '<path d="M28 8h18v18L24 48 8 32z"/><circle cx="38" cy="16" r="3"/>',
    'club': '<path d="M8 18h40v6a4 4 0 0 0 0 8v6H8v-6a4 4 0 0 0 0-8z"/><path d="M30 18v20" stroke-dasharray="3 3"/>',
    'kitchen': '<path d="M14 26h28v20a4 4 0 0 1-4 4H18a4 4 0 0 1-4-4z"/><path d="M10 26h36"/><path d="M22 20c0-6 12-6 12 0"/><path d="M28 14v-4"/>',
    'events': '<path d="M28 6l6 13 14 2-10 10 2 14-12-7-12 7 2-14L8 21l14-2z"/>',
}
ICON_LABELS = {'pub': 'Pubs and bars', 'restaurant': 'Restaurants', 'cafe': 'Cafés', 'takeaway': 'Takeaways',
               'retail': 'Shops', 'club': 'Clubs', 'kitchen': 'Kitchens', 'events': 'Events'}


def icon_png(name, colour, size=256):
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 56 56" width="{size}" height="{size}">'
           f'<g fill="none" stroke="{colour}" stroke-width="3.2" stroke-linecap="round" stroke-linejoin="round">'
           f'{ICONS[name]}</g></svg>')
    doc = pymupdf.open(stream=svg.encode(), filetype='svg')
    pix = doc[0].get_pixmap(alpha=True, dpi=72 * 4)
    im = Image.frombytes('RGBA', (pix.width, pix.height), pix.samples)
    return im.resize((size, size), Image.LANCZOS)


for n in ICONS:
    icon_png(n, LIMEH).save(os.path.join(V2, 'icons', f'{n}.png'))
    icon_png(n, INKH).save(os.path.join(V2, 'icons', f'{n}-ink.png'))


# ---------- redrawn marketing pictures (scanner) ----------
def cutout(path):
    """Product on a white studio background -> RGBA with the background removed."""
    img = cv2.imread(path)
    h, w = img.shape[:2]
    m = np.zeros((h + 2, w + 2), np.uint8)
    flood = img.copy()
    for seed in ((0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)):
        cv2.floodFill(flood, m, seed, (0, 0, 0), (6, 6, 6), (6, 6, 6), cv2.FLOODFILL_MASK_ONLY | (255 << 8))
    alpha = 255 - m[1:-1, 1:-1]
    alpha = cv2.GaussianBlur(alpha, (3, 3), 0)
    rgba = cv2.cvtColor(img, cv2.COLOR_BGR2RGBA)
    rgba[..., 3] = alpha
    im = Image.fromarray(rgba)
    return im.crop(im.getbbox())


def put(canvas, im, box):
    """Fit im inside box (x0,y0,x1,y1), centred at the bottom."""
    x0, y0, x1, y1 = box
    s = min((x1 - x0) / im.width, (y1 - y0) / im.height)
    r = im.resize((int(im.width * s), int(im.height * s)), Image.LANCZOS)
    canvas.paste(r, (x0 + (x1 - x0 - r.width) // 2, y1 - r.height), r)


def brand_corner(c, d, dark_bg=False):
    lg = LOGO_LIGHT if dark_bg else LOGO_DARK
    lg = lg.resize((300, int(300 * lg.height / lg.width)), Image.LANCZOS)
    c.paste(lg, (c.width - 300 - 70, c.height - lg.height - 70), lg)


def qr_img(data, px):
    q = segno.make(data, error='m')
    n = q.symbol_size(scale=1, border=0)[0]
    im = Image.new('L', (n, n), 255)
    for y, row in enumerate(q.matrix):
        for x, v in enumerate(row):
            if v:
                im.putpixel((x, y), 0)
    return im.resize((px, px), Image.NEAREST).convert('RGB')


def barcode_img(w, h, seed):
    rng = np.random.default_rng(seed)
    im = Image.new('RGB', (w, h), 'white')
    d = ImageDraw.Draw(im)
    x = 8
    while x < w - 8:
        bw = int(rng.integers(2, 7))
        if rng.random() > 0.45:
            d.rectangle((x, 6, x + bw, h - 22), fill='black')
        x += bw + int(rng.integers(1, 4))
    d.text((10, h - 20), '5 012345 678900', font=font(15, 500), fill='black')
    return im


def promo_codes(scanner):
    c = Image.new('RGB', (1600, 1600), CREAM)
    d = ImageDraw.Draw(c)
    d.text((90, 110), 'Reads every code', font=font(92, 800), fill=INK)
    d.text((90, 230), 'Barcodes, QR codes, vouchers and gift cards,', font=font(40, 400), fill=(50, 52, 45))
    d.text((90, 282), 'straight onto the bill in Vesopa EPOS.', font=font(40, 400), fill=(50, 52, 45))
    tiles = [('EAN / UPC', barcode_img(300, 150, 1)), ('QR code', qr_img('https://vesopaepos.com', 170)),
             ('Code 128', barcode_img(300, 150, 7)), ('Data Matrix', qr_img('VESOPA-VOUCHER-2026', 170)),
             ('PDF417', barcode_img(300, 110, 3)), ('Gift card', qr_img('GIFT-50-GBP', 170))]
    for i, (label, im) in enumerate(tiles):
        x = 90 + (i % 2) * 370
        y = 420 + (i // 2) * 330
        d.rounded_rectangle((x, y, x + 340, y + 290), radius=22, fill='white')
        c.paste(im, (x + (340 - im.width) // 2, y + 30 + (180 - im.height) // 2))
        d.text((x + 24, y + 238), label, font=font(30, 700), fill=INK)
        d.rectangle((x + 24, y + 228, x + 64, y + 232), fill=LIME)
    put(c, scanner, (860, 380, 1540, 1380))
    d.rounded_rectangle((90, 1420, 820, 1500), radius=40, fill=INK)
    d.text((130, 1440), '1D + 2D, hands free', font=font(36, 700), fill=LIME)
    brand_corner(c, d)
    return c


def promo_phone(scanner):
    c = Image.new('RGB', (1600, 1600), INK)
    d = ImageDraw.Draw(c)
    d.text((90, 110), 'Reads phone screens', font=font(92, 800), fill='white')
    d.text((90, 230), 'E-vouchers, loyalty passes and QR tickets scan', font=font(40, 400), fill=(210, 212, 200))
    d.text((90, 282), 'from a customer’s phone. No paper needed.', font=font(40, 400), fill=(210, 212, 200))
    put(c, scanner, (120, 420, 900, 1450))
    # A phone showing a Vesopa pass, with the scan beam.
    px, py, pw, ph = 1010, 640, 420, 820
    beam = Image.new('RGBA', c.size, (0, 0, 0, 0))
    bd = ImageDraw.Draw(beam)
    bd.polygon([(640, 900), (640, 1000), (px + 60, py + 470), (px + 60, py + 300)], fill=(220, 40, 40, 70))
    c.paste(beam, (0, 0), beam)
    d.rounded_rectangle((px, py, px + pw, py + ph), radius=60, fill=(40, 42, 38))
    d.rounded_rectangle((px + 16, py + 16, px + pw - 16, py + ph - 16), radius=46, fill=CREAM)
    lg = LOGO_DARK.resize((220, int(220 * LOGO_DARK.height / LOGO_DARK.width)), Image.LANCZOS)
    c.paste(lg, (px + (pw - 220) // 2, py + 80), lg)
    d.text((px + 60, py + 150), 'Loyalty pass', font=font(34, 700), fill=INK)
    q = qr_img('https://vesopaepos.com/loyalty', 260)
    c.paste(q, (px + (pw - 260) // 2, py + 230))
    d.text((px + 60, py + 520), '240 points', font=font(40, 800), fill=OLIVE)
    d.text((px + 60, py + 576), 'Show at the till', font=font(28, 400), fill=(70, 70, 65))
    d.rounded_rectangle((90, 1420, 860, 1500), radius=40, fill=LIME)
    d.text((130, 1440), 'Senses the code automatically', font=font(36, 700), fill=INK)
    brand_corner(c, d, dark_bg=True)
    return c


def promo_venues(scanner):
    c = Image.new('RGB', (1600, 1600), CREAM)
    d = ImageDraw.Draw(c)
    t = 'Made for hospitality'
    d.text(((1600 - d.textlength(t, font=font(84, 800))) / 2, 100), t, font=font(84, 800), fill=INK)
    t = 'One scanner for the bar, the counter and the kiosk.'
    d.text(((1600 - d.textlength(t, font=font(38, 400))) / 2, 215), t, font=font(38, 400), fill=(50, 52, 45))
    put(c, scanner, (600, 700, 1000, 1130))
    names = ['pub', 'restaurant', 'cafe', 'takeaway', 'retail', 'club']
    cx, cy, r = 800, 920, 560
    for i, n in enumerate(names):
        ang = np.deg2rad(-90 + i * 60)
        x, y = cx + r * np.cos(ang), cy + r * 0.78 * np.sin(ang)
        d.ellipse((x - 120, y - 120, x + 120, y + 120), fill=INK)
        ic = icon_png(n, LIMEH, 150)
        c.paste(ic, (int(x - 75), int(y - 85)), ic)
        lab = ICON_LABELS[n]
        ft = font(30, 700)
        d.text((x - d.textlength(lab, font=ft) / 2, y + 128), lab, font=ft, fill=INK)
    brand_corner(c, d)
    return c


# ---------- the products ----------
def load(path):
    return Image.open(path).convert('RGB')


S1_CLEAR = (345, 548, 420, 578)
S2_CLEAR = (362, 548, 440, 578)

# Each photo: (file, screen or None, screen quad, [logo placements]); logo placement = (quad, dark, opacity, clear box)
PRODUCTS = {
    'WING': ('till-wing', [
        ('Wing 1/WING-15.6+11.6-A2.jpg', EPOS, [[454, 202], [1612, 392], [1312, 1353], [188, 1033]], []),
        ('Wing 1/WING-15.6+11.6-B1.jpg', DISPLAY, [[410, 395], [1142, 392], [986, 997], [258, 943]], []),
        ('Wing 1/WING-15.6+11.6-B2.jpg', DISPLAY, [[285, 437], [1232, 441], [1153, 1056], [198, 1017]], []),
        ('Wing 1/WING-B1.jpg', None, None, [([[760, 290], [1240, 290], [1240, 359], [760, 359]], True, 0.55, None)]),
    ]),
    'WING-PLUS': ('till-wing-plus', [
        ('Wing Plus/WING PLUS-F1.jpg', EPOS, [[120, 201], [1784, 200], [1785, 1142], [121, 1143]], []),
        ('Wing Plus/WING PLUS-S1.jpg', PAY, [[437, 230], [1613, 237], [1447, 1058], [258, 936]], []),
        ('Wing Plus/WING PLUS-S1(1).jpg', EPOS, [[293, 133], [1551, 235], [1832, 982], [554, 978]], []),
        ('Wing Plus/WING PLUS-B1.jpg', DISPLAY, [[254, 516], [1224, 459], [1092, 1182], [116, 1169]], []),
        ('Wing Plus/WING PLUS-B2.jpg', DISPLAY, [[259, 518], [1273, 799], [1153, 1484], [166, 1162]], []),
        ('Wing Plus/WING PLUS-B3.jpg', None, None, [([[805, 225], [1285, 225], [1285, 294], [805, 294]], False, 0.8, None)]),
    ]),
    'KDS-2150': ('kds-2150', [
        ('KDS-2150/KDS-2150-F1.jpg', KITCHEN, [[197, 447], [1296, 445], [1296, 1057], [199, 1060]], []),
        ('KDS-2150/KDS-2150-A1.jpg', KITCHEN, [[187, 435], [1268, 357], [1266, 1143], [188, 1084]], []),
        ('KDS-2150/KDS-2150-B1.jpg', None, None, [([[560, 425], [900, 425], [900, 474], [560, 474]], False, 0.8, None)]),
        ('KDS-2150/KDS-2150-B2.jpg', None, None, []),
        ('KDS-2150/KDS-2150-A2.jpg', None, None, []),
    ]),
    'AIO-1521': ('kiosk-aio-1521', [
        ('AIO-1521/AIO-1521-3.jpg', KIOSK, [[320, 258], [681, 258], [697, 928], [305, 928]],
         [([[330, 1172], [530, 1172], [530, 1201], [330, 1201]], False, 0.8, None)]),
        ('AIO-1521/AIO-1521-1.jpg', KIOSK_MENU, [[382, 296], [657, 215], [552, 944], [288, 891]],
         [([[278, 1150], [380, 1150], [380, 1165], [278, 1165]], False, 0.8, None)]),
        ('AIO-1521/AIO-1521-2.png', KIOSK, [[1775, 324], [2805, 602], [3245, 2465], [2105, 2471]], []),
    ]),
    'CP-80303': ('printer-cp-80303', [
        ('CP-80303/CP-80303-A1.jpg', None, None, [([[290, 630], [490, 630], [490, 659], [290, 659]], False, 0.85, None)]),
        ('CP-80303/CP-80303-S1.jpg', None, None, [([[168, 577], [318, 613], [318, 634], [168, 598]], False, 0.85, None)]),
        ('CP-80303/CP-80303-A2.jpg', None, None, [([[280, 640], [480, 640], [480, 669], [280, 669]], False, 0.85, None)]),
        ('CP-80303/CP-80303-S2.jpg', None, None, [([[150, 583], [350, 637], [350, 663], [150, 609]], False, 0.85, None)]),
        ('CP-80303/CP-80303-S4.jpg', None, None, []),
        ('CP-80303/CP-80303-S3.jpg', None, None, []),
        ('CP-80303/CP-80303-S5.jpg', None, None, []),
        ('CP-80303/CP-80303-S6.jpg', None, None, []),
        ('CP-80303/CP-80303-S7.jpg', None, None, []),
        ('CP-80303/CP-80303-B1.jpg', None, None, []),
        ('CP-80303/CP-80303-B2.jpg', None, None, []),
    ]),
    'CP-80310': ('printer-cp-80310', [
        ('CP-80310/CP-80310-S1.jpg', None, None, [([[390, 1348], [880, 1453], [880, 1523], [390, 1418]], False, 0.8, None)]),
        ('CP-80310/CP-80310-F1.jpg', None, None, [([[740, 1440], [1220, 1440], [1220, 1509], [740, 1509]], False, 0.8, None)]),
        ('CP-80310/CP-80310-S3.jpg', None, None, [([[430, 1390], [930, 1502], [930, 1574], [430, 1460]], False, 0.8, None)]),
        ('CP-80310/CP-80310-A1.jpg', None, None, []),
        ('CP-80310/CP-80310-A2.jpg', None, None, []),
        ('CP-80310/CP-80310-A3.jpg', None, None, []),
        ('CP-80310/CP-80310-F2.jpg', None, None, []),
        ('CP-80310/CP-80310-S2.jpg', None, None, []),
        ('CP-80310/CP-80310-B1.jpg', None, None, []),
    ]),
    'BS-A727': ('scanner-bs-a727', [
        ('BS-A727/BS-727-S1.jpg', None, None, [([[328, 554], [438, 554], [438, 570], [328, 570]], False, 0.85, S1_CLEAR)]),
        ('BS-A727/BS-727-S2.jpg', None, None, [([[346, 554], [456, 554], [456, 570], [346, 570]], False, 0.85, S2_CLEAR)]),
        ('promo:codes', None, None, []),
        ('promo:phone', None, None, []),
        ('promo:venues', None, None, []),
        ('BS-A727/BS-727-B1.jpg', None, None, []),
        ('BS-A727/BS-727-B2.jpg', None, None, []),
        ('BS-A727/BS-727-A1.jpg', None, None, []),
    ]),
}


def square(im, size=1200, pad=0.04, bg=(255, 255, 255)):
    im = im.convert('RGB')
    w, h = im.size
    if w == h and pad == 0:
        return im.resize((size, size), Image.LANCZOS)
    s = int(max(w, h) * (1 + pad * 2))
    b = Image.new('RGB', (s, s), bg)
    b.paste(im, ((s - w) // 2, (s - h) // 2))
    return b.resize((size, size), Image.LANCZOS)


def fit(im, maxw):
    w, h = im.size
    return im.resize((maxw, int(h * maxw / w)), Image.LANCZOS) if w > maxw else im


scanner_cut = cutout(P('BS-A727', 'BS-727-S1.jpg'))
scanner_branded = None
counts = {}
for sku, (hero, photos) in PRODUCTS.items():
    for old in glob.glob(os.path.join(V2, 'hw', f'{sku.lower()}-*.webp')):
        os.remove(old)
    n = 0
    for rel, scr, quad, logos in photos:
        promo = rel.startswith('promo:')
        if promo:
            im = {'codes': promo_codes, 'phone': promo_phone, 'venues': promo_venues}[rel[6:]](scanner_branded or scanner_cut)
        else:
            im = load(P(*rel.split('/')))
            if scr is not None:
                im = screen(im, scr, quad)
            for q, dark, op, clear in logos:
                im = logo(im, q, dark, op, clear)
            if rel.endswith('BS-727-S1.jpg'):
                # The branded scanner is the one used in the redrawn pictures.
                tmp = os.path.join(V2, 'hw', '_scan.png')
                im.save(tmp)
                scanner_branded = cutout(tmp)
                os.remove(tmp)
        n += 1
        if n == 1:
            fit(im, 1600).save(os.path.join(V2, hero + '.jpg'), quality=90, optimize=True, progressive=True)
            fit(im, 760).save(os.path.join(V2, 'sm', hero + '.webp'), quality=84, method=6)
        square(im, pad=0 if promo else 0.04).save(os.path.join(V2, 'hw', f'{sku.lower()}-{n}.webp'), quality=86, method=6)
    counts[sku] = n
    print(sku, hero, n, 'photos')

# Photo counts back into the catalogue.
jp = os.path.join(WEB, 'src', 'hardware-products.json')
text = open(jp, encoding='utf-8').read()
for sku, n in counts.items():
    text = re.sub(r'("sku": "%s",[^\n]*\n\s*"hero": "[^"]+", "photos": )\d+' % re.escape(sku), lambda m: m.group(1) + str(n), text)
open(jp, 'w', encoding='utf-8', newline='\n').write(text)
json.loads(text)
