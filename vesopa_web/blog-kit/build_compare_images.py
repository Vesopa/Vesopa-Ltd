"""The pictures for the two comparison posts of 24 December 2026, in the style of
build_images.py (same colours, letters, logo and layout). Runs anywhere: every
picture it uses is in this repository.

    python3 blog-kit/build_compare_images.py [name ...]      writes blog-kit/img/

The three card machines are our own drawings, made from each maker's published
size and shape, because their product photos belong to them. Their logos are the
official files, never redrawn, recoloured or put on a drawing.
"""
import base64, io, pathlib, sys
from PIL import Image, ImageChops, ImageDraw, ImageFilter
from playwright.sync_api import sync_playwright

HERE = pathlib.Path(__file__).resolve().parent; OUT = HERE / 'img'; REPO = HERE.parents[1]
A = REPO / 'vesopa_web/public/assets/v2'; LG = A / 'logos'; STRIPE = REPO / 'vesopasoftware/site/assets/partners/stripe.svg'
GO = REPO / 'vesopa_go/web/site/img/shots'

def data(im, fmt='PNG'):
    b = io.BytesIO(); im.save(b, fmt); return f'data:image/{fmt.lower()};base64,' + base64.b64encode(b.getvalue()).decode()
def uri(f, crop=None, w=1500):
    f = pathlib.Path(f)
    if f.suffix == '.svg': return 'data:image/svg+xml;base64,' + base64.b64encode(f.read_bytes()).decode()
    im = Image.open(f); im = im.convert('RGBA' if f.suffix == '.png' else 'RGB')
    if crop: im = im.crop(crop)
    if im.width > w: im = im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
    return data(im)
def cutout(f, w=1100, holes=()):
    """A product photo without its white studio background: only the white that touches the
    edge goes, and the holes named (as fractions of the picture), such as one through a stand."""
    im = Image.open(f).convert('RGB'); im = im.resize((w, round(im.height * w / im.width)), Image.LANCZOS)
    flat = im.copy(); key = (255, 0, 255)
    for x in range(0, im.width, 40):
        for y in (0, im.height - 1):
            if min(flat.getpixel((x, y))) > 240: ImageDraw.floodfill(flat, (x, y), key, thresh=26)
    for y in range(0, im.height, 40):
        for x in (0, im.width - 1):
            if min(flat.getpixel((x, y))) > 240: ImageDraw.floodfill(flat, (x, y), key, thresh=26)
    for hx, hy in holes: ImageDraw.floodfill(flat, (round(hx * im.width), round(hy * im.height)), key, thresh=26)
    mask = Image.new('L', im.size, 0)
    d = ImageChops.difference(flat, Image.new('RGB', im.size, key)).convert('L').point(lambda v: 255 if v else 0)
    mask.paste(d); mask = mask.filter(ImageFilter.MinFilter(3)).filter(ImageFilter.GaussianBlur(.8))
    im.putalpha(mask); return data(im.crop(mask.getbbox()))

FONT = 'data:font/ttf;base64,' + base64.b64encode((REPO / 'tool/fonts/Archivo.ttf').read_bytes()).decode()
CSS = f"""@font-face{{font-family:Archivo;src:url({FONT});font-weight:100 900}}*{{box-sizing:border-box;margin:0}}
body{{width:1600px;background:#0B0E0A;color:#F2EFE6;font-family:Archivo;overflow:hidden;position:relative}}
.bg{{position:absolute;inset:0;background:radial-gradient(900px 700px at 80% 40%,rgba(165,199,21,.22),transparent 70%),linear-gradient(160deg,#12160f,#0B0E0A 60%)}}
.bg.mid{{background:radial-gradient(1000px 620px at 50% 46%,rgba(165,199,21,.17),transparent 72%),linear-gradient(160deg,#12160f,#0B0E0A 60%)}}
.sl{{position:absolute;left:0;bottom:0;width:100%;height:10px;background:#A5C715}}
.t{{position:absolute;left:84px;top:78px;width:690px}}.t img.w{{height:44px;display:block}}
.k{{margin-top:96px;font-size:26px;font-weight:700;color:#A5C715}}h1{{font-size:78px;line-height:1.02;font-weight:800;letter-spacing:-1.5px;margin-top:20px}}
.lgs{{display:flex;gap:16px;margin-top:44px}}.lg{{display:inline-flex;align-items:center;justify-content:center;background:#fff;border-radius:16px;padding:0 26px;height:84px;min-width:150px}}.lg img{{height:42px;max-width:190px;object-fit:contain}}.lg img.st{{height:62px}}
.ph{{border-radius:44px;border:9px solid #20251c;overflow:hidden;box-shadow:0 40px 90px rgba(0,0,0,.6);background:#000}}.ph img{{display:block;width:100%}}
.win{{border-radius:18px;overflow:hidden;box-shadow:0 40px 90px rgba(0,0,0,.6);border:1px solid #2b3126}}.win img{{display:block;width:100%}}
.abs{{position:absolute}}
.n{{display:flex;align-items:center;justify-content:center;width:66px;height:66px;border-radius:50%;background:#A5C715;color:#0B0E0A;font-size:38px;font-weight:800;border:6px solid #0B0E0A}}
.cap,.sub,.lg,.n{{position:relative;z-index:3}}.n.abs{{position:absolute}}
.cap{{font-size:32px;font-weight:700;text-align:center}}.sub{{font-size:23px;font-weight:500;color:#aab3a2;text-align:center;margin-top:8px}}
.bank{{width:420px;height:264px;border-radius:26px;background:linear-gradient(135deg,#c2e33a,#A5C715 45%,#7f9b0c);box-shadow:0 40px 80px rgba(0,0,0,.55);color:#0B0E0A}}
.bank i{{position:absolute;left:34px;top:96px;width:62px;height:46px;border-radius:9px;background:linear-gradient(135deg,#f3e9c4,#cdb974);box-shadow:inset 0 0 0 2px rgba(0,0,0,.16)}}
.bank b{{position:absolute;left:34px;bottom:34px;font-size:27px;letter-spacing:4px;font-weight:600;opacity:.75}}
/* The drawn machines */
.m{{position:relative;background:linear-gradient(105deg,#7a8074,#3c4138 12%,#22261e 50%,#454b40 90%,#80877a);box-shadow:0 50px 90px rgba(0,0,0,.65),inset 0 2px 1px rgba(255,255,255,.28),inset 0 -6px 14px rgba(0,0,0,.6)}}
.m .s{{position:absolute;background:linear-gradient(180deg,#fafbf6,#e9eee0);color:#12160f;overflow:hidden;box-shadow:0 0 0 5px #070905}}
.m .s:after{{content:'';position:absolute;inset:0;background:linear-gradient(300deg,rgba(18,22,15,.10),transparent 38%)}}
.s .a{{text-align:center;font-weight:800;letter-spacing:-1px}}.s .c{{text-align:center;font-weight:600;color:#5b6552}}
.wave{{display:block;margin:0 auto}}"""
mark = uri(A / 'logo-on-dark.png')
WAVE = lambda s, c='#12160f': f'<svg class=wave width={s} height={s} viewBox="0 0 48 48" fill="none" stroke="{c}" stroke-width="4" stroke-linecap="round"><path d="M12 17c3 4 3 10 0 14M20 13c5 6 5 16 0 22M28 9c7 8 7 22 0 30"/></svg>'
def logos(*names):
    f = {'teya': f'<img src="{uri(LG/"teya.svg")}">', 'dojo': f'<img src="{uri(LG/"dojo.png")}">', 'stripe': f'<img class=st src="{uri(STRIPE)}">'}
    return ''.join(f'<span class=lg>{f[n]}</span>' for n in names)
def cover(k, h, art, lg=''):
    return 900, f'<div class=bg></div>{art}<div class=t><img class=w src="{mark}"><div class=k>{k}</div><h1>{h}</h1>{f"<div class=lgs>{lg}</div>" if lg else ""}</div><div class=sl></div>'
def ph(src, st, crop=None): return f'<div class="ph abs" style="{st}"><img src="{uri(src, crop, 900)}"></div>'

def machine(w, h, r, screen, amount=74, pay='Tap or insert card', extra=''):
    x, y, sw, sh, sr = screen
    return f'''<div class=m style="width:{w}px;height:{h}px;border-radius:{r}">{extra}<div class=s style="left:{x}px;top:{y}px;width:{sw}px;height:{sh}px;border-radius:{sr}px">
    <div class=c style="margin-top:{round(sh*.13)}px;font-size:21px">To pay</div><div class=a style="font-size:{amount}px;margin-top:4px">£24.50</div>
    <div style="margin-top:{round(sh*.10)}px">{WAVE(round(sh*.24))}</div><div class=c style="font-size:20px;margin-top:{round(sh*.06)}px">{pay}</div></div></div>'''
# Teya Pro: a 6.7" screen under a printer. Dojo Go Max: 6.5", 187 x 80 mm, with a printer. Stripe S700: smaller, square-shouldered, no printer.
SLOT = '<div style="position:absolute;left:46px;right:46px;top:26px;height:12px;border-radius:6px;background:#050704;box-shadow:0 1px 0 rgba(255,255,255,.18)"></div><div style="position:absolute;left:62px;right:62px;top:-58px;height:86px;background:linear-gradient(180deg,#fff,#e4e6dd);border-radius:3px 3px 0 0;box-shadow:0 -6px 24px rgba(0,0,0,.3)"><div style="margin:16px 22px 0;height:6px;background:#c6cbbd"></div><div style="margin:9px 60px 0 22px;height:6px;background:#d6dace"></div></div>'
TEYA = machine(296, 586, '46px 46px 40px 40px', (20, 76, 256, 474, 20), 66, extra=SLOT)
DOJO = machine(272, 566, '34px 34px 54px 54px', (16, 66, 240, 446, 14), 62, extra=SLOT)
S700 = machine(252, 474, '30px', (18, 24, 216, 372, 14), 56, extra='<div style="position:absolute;left:50%;bottom:30px;width:56px;height:6px;margin-left:-28px;border-radius:3px;background:#3b4136"></div>')
def stand(m, lg, name, sub): return f'<div style="display:flex;flex-direction:column;align-items:center;width:440px"><div style="height:650px;display:flex;align-items:flex-end">{m}</div><div style="margin-top:40px">{logos(lg)}</div><div class=cap style="margin-top:20px">{name}</div><div class=sub>{sub}</div></div>'

till = lambda f, *holes: cutout(A / f, 1100, holes)
def screens():
    shots = [('iphone-01-sale.webp', 'Ring up the order', (0, 705, 760, 1640)), ('android-02-pay.webp', 'Choose Tap to Pay', (0, 0, 620, 763)), ('android-05-approved.webp', 'Print or email the receipt', (0, 90, 620, 853))]
    return ''.join(f'<div style="width:420px"><div style="position:relative"><div class=ph style="width:420px"><img src="{uri(GO/f, crop, 900)}"></div><div class="n abs" style="left:-26px;top:-26px">{i}</div></div><div class=cap style="margin-top:40px">{c}</div></div>' for i, (f, c, crop) in enumerate(shots, 1))
def part(pic, w, n, name):
    return f'<div style="width:{w}px;display:flex;flex-direction:column;align-items:center"><div style="height:560px;display:flex;align-items:flex-end;width:100%">{pic}</div><div style="display:flex;align-items:center;gap:14px;margin-top:56px;white-space:nowrap"><div class=n>{n}</div><div class=cap>{name}</div></div></div>'
cut = lambda f, *holes: f'<img src="{till(f, *holes)}" style="width:100%;display:block;filter:drop-shadow(0 26px 30px rgba(0,0,0,.6)) drop-shadow(0 0 1px rgba(255,255,255,.35))">'

J = {
 'tap-compared-cover': lambda: cover('go.vesopa.com', 'Tap to Pay, compared',
    '<div class="bank abs" style="left:1130px;top:112px;transform:rotate(-14deg)"><i></i><b>••••  ••••</b><div class=abs style="right:28px;top:26px">' + WAVE(62, '#0B0E0A') + '</div></div>'
    + ph(GO / 'android-02-pay.webp', 'left:900px;top:176px;width:392px;transform:rotate(5deg)'), logos('teya', 'dojo', 'stripe')),
 'tap-compared-go': lambda: (900, f'<div class="bg mid"></div><div class=abs style="inset:0;display:flex;justify-content:center;gap:96px;padding-top:134px">{screens()}</div>'),
 'tap-compared-machines': lambda: (980, f'<div class="bg mid"></div><div class=abs style="inset:0;display:flex;justify-content:center;gap:50px;padding-top:26px">'
    + stand(TEYA, 'teya', 'Teya Pro', '6.7″ screen, built-in printer') + stand(DOJO, 'dojo', 'Dojo Go Max', '6.5″ screen, built-in printer') + stand(S700, 'stripe', 'Stripe Reader S700', 'Runs with your till app') + '</div>'),
 'epos-compared-cover': lambda: cover('vesopaepos.com', 'UK till systems, compared', f'<img class=abs src="{till("till-wing.jpg")}" style="left:800px;top:96px;width:770px;filter:drop-shadow(0 50px 60px rgba(0,0,0,.65))">'),
 'epos-compared-system': lambda: (780, '<div class="bg mid"></div><div class=abs style="inset:0;display:flex;justify-content:center;gap:66px;padding-top:32px">'
    + part(cut('till-wing-plus.jpg', (.47, .655)), 460, 1, 'Till') + part(cut('kds-181.jpg'), 410, 2, 'Kitchen screen')
    + part(f'<div class=ph style="width:210px;border-width:7px;border-radius:30px;margin:0 auto"><img src="{uri(GO/"android-02-pay.webp", None, 700)}"></div>', 210, 3, 'Phone') + part(cut('printer-cp-80303.jpg'), 230, 4, 'Printer') + '</div>'),
}
if __name__ == '__main__':
    OUT.mkdir(exist_ok=True); want = sys.argv[1:] or list(J)
    with sync_playwright() as p:
        try: b = p.chromium.launch()
        except Exception: b = p.chromium.launch(executable_path='/opt/pw-browsers/chromium')
        for n in want:
            h, html = J[n]()
            pg = b.new_page(viewport={'width': 1600, 'height': h}); pg.set_content(f'<meta charset=utf-8><style>{CSS}body{{height:{h}px}}</style>{html}'); pg.evaluate('document.fonts.ready'); pg.wait_for_timeout(200)
            f = OUT / f'blog-{n}.jpg'; Image.open(io.BytesIO(pg.screenshot())).convert('RGB').save(f, quality=86, optimize=True); pg.close(); print(f.name, f.stat().st_size // 1024, 'KB')
        b.close()
