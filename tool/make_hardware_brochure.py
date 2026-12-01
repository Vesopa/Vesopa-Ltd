"""Vesopa spec sheets (one PDF per product) and the hardware brochure, built from
vesopa_web/src/hardware-products.json and vesopa_web/src/vesopa-apps.js so they
always match the website.

    python -I tool/make_hardware_brochure.py

Writes, under vesopa_web/public/assets/v2:
  spec/<slug>.pdf                       2 A4 pages: the product, then its specification and apps
  Vesopa-EPOS-Hardware-Brochure.pdf     cover, every product's two pages, a back page

Vesopa's palette (#0B0E0A ink, #A5C715 lime, #5E7A0E olive, #F2EFE6 cream), the
Archivo font, Vesopa screens on the devices, Vesopa's own venue icons. No
supplier name, logo or cost anywhere (owner, 2026-12-01). Run
tool/make_hardware_photos.py first: it makes the photos and icons used here.
Needs Playwright's Chromium (pip install playwright; playwright install chromium)
and Node (to read the apps list).
"""
import html
import json
import os
import pathlib
import subprocess
import sys

import pymupdf
import segno
from playwright.sync_api import sync_playwright

ROOT = pathlib.Path(__file__).resolve().parents[1]
WEB = ROOT / 'vesopa_web'
PUB = WEB / 'public'
V2 = PUB / 'assets' / 'v2'
SPEC = V2 / 'spec'
SPEC.mkdir(exist_ok=True)
DATA = json.loads((WEB / 'src' / 'hardware-products.json').read_text(encoding='utf-8'))
ICONS = json.loads((WEB / 'src' / 'feature-icons.json').read_text(encoding='utf-8'))
SITE = 'https://vesopaepos.com'
FONT = (ROOT / 'tool' / 'fonts' / 'Archivo.ttf').as_uri()


def node():
    for c in ('node', os.path.expandvars(r'%LOCALAPPDATA%\Programs\node\node-v26.14.0-win-x64\node.exe')):
        try:
            subprocess.run([c, '-v'], capture_output=True, check=True)
            return c
        except Exception:
            continue
    sys.exit('Node is needed to read vesopa_web/src/vesopa-apps.js')


APPS = json.loads(subprocess.run(
    [node(), '-e', "const a=require('./vesopa_web/src/vesopa-apps.js');console.log(JSON.stringify({all:a.all(),per:Object.fromEntries(Object.keys(a.FOR_PRODUCT).map(k=>[k,a.forProduct(k)]))}))"],
    cwd=ROOT, capture_output=True, text=True, check=True).stdout)

e = html.escape
gbp = lambda n: '£{:,.2f}'.format(n).replace('.00', '')
gbp2 = lambda n: '£{:,.2f}'.format(n)
uri = lambda p: pathlib.Path(p).as_uri()
CAT = {'till': 'Till', 'kitchen': 'Kitchen screen', 'printer': 'Printer', 'scanner': 'Scanner', 'kiosk': 'Self-service kiosk'}
VENUES = [('pub', 'Pubs and bars'), ('restaurant', 'Restaurants'), ('cafe', 'Cafés'), ('takeaway', 'Takeaways'), ('club', 'Clubs'), ('events', 'Events')]


def qr_svg(url):
    q = segno.make(url, error='m')
    import io
    b = io.BytesIO()
    q.save(b, kind='svg', scale=4, border=0, dark='#0B0E0A', light=None, xmldecl=False, svgns=True)
    return b.getvalue().decode()


CSS = f"""
@font-face {{ font-family: Archivo; src: url('{FONT}'); font-weight: 100 900; font-stretch: 62% 125%; }}
@page {{ size: A4; margin: 0; }}
* {{ box-sizing: border-box; }}
html, body {{ margin: 0; padding: 0; font-family: Archivo, sans-serif; color: #0B0E0A; -webkit-print-color-adjust: exact; print-color-adjust: exact; }}
.page {{ width: 210mm; height: 297mm; position: relative; overflow: hidden; page-break-after: always; background: #fff; }}
.page:last-child {{ page-break-after: auto; }}
.band {{ background: #0B0E0A; color: #F2EFE6; padding: 11mm 14mm 9mm; display: flex; justify-content: space-between; align-items: center; }}
.band img.logo {{ height: 8.5mm; }}
.band .tag {{ font-size: 9pt; letter-spacing: .14em; text-transform: uppercase; color: #A5C715; font-weight: 700; }}
.wrap {{ padding: 9mm 14mm 0; }}
.eyebrow {{ font-size: 9pt; letter-spacing: .14em; text-transform: uppercase; color: #5E7A0E; font-weight: 800; margin: 0 0 2mm; }}
h1 {{ font-size: 27pt; line-height: 1.02; margin: 0 0 3mm; font-weight: 800; font-stretch: 92%; }}
.lede {{ font-size: 11.5pt; line-height: 1.45; margin: 0 0 5mm; color: #2a2d26; }}
.hero {{ background: #F2EFE6; border-radius: 6mm; height: 112mm; display: flex; align-items: center; justify-content: center; padding: 6mm; }}
.hero img {{ max-width: 100%; max-height: 100%; object-fit: contain; mix-blend-mode: multiply; }}
.row {{ display: flex; gap: 6mm; margin-top: 6mm; }}
.price {{ background: #0B0E0A; color: #fff; border-radius: 5mm; padding: 5mm 6mm; min-width: 58mm; }}
.price b {{ font-size: 24pt; display: block; line-height: 1; }}
.price span {{ font-size: 9pt; color: #c9cfba; display: block; margin-top: 1.5mm; }}
.price .stock {{ color: #A5C715; font-weight: 700; margin-top: 3mm; }}
ul.hl {{ list-style: none; margin: 0; padding: 0; display: grid; gap: 2.4mm; flex: 1; }}
ul.hl li {{ font-size: 10.5pt; line-height: 1.4; padding-left: 6mm; position: relative; }}
ul.hl li:before {{ content: ''; position: absolute; left: 0; top: 1.6mm; width: 3mm; height: 3mm; border-radius: 1mm; background: #A5C715; }}
.venues {{ position: absolute; left: 0; right: 0; bottom: 14mm; padding: 0 14mm; }}
.venues h3, .sec h3 {{ font-size: 9pt; letter-spacing: .14em; text-transform: uppercase; color: #5E7A0E; margin: 0 0 3mm; font-weight: 800; }}
.vrow {{ display: grid; grid-template-columns: repeat(6, 1fr); gap: 3mm; }}
.v {{ text-align: center; font-size: 8pt; font-weight: 700; }}
.v i {{ display: flex; align-items: center; justify-content: center; width: 15mm; height: 15mm; margin: 0 auto 1.5mm; border-radius: 50%; background: #0B0E0A; }}
.v i img {{ width: 9mm; height: 9mm; }}
.foot {{ position: absolute; left: 14mm; right: 14mm; bottom: 6mm; display: flex; justify-content: space-between; font-size: 7.5pt; color: #6b6f64; border-top: .3mm solid #e2ded2; padding-top: 2mm; }}
.gal {{ display: grid; grid-template-columns: repeat(4, 1fr); gap: 3mm; margin-bottom: 6mm; }}
.gal div {{ background: #F2EFE6; border-radius: 3mm; aspect-ratio: 1; display: flex; align-items: center; justify-content: center; overflow: hidden; }}
.gal img {{ width: 100%; height: 100%; object-fit: contain; mix-blend-mode: multiply; }}
.two {{ display: grid; grid-template-columns: 1.35fr 1fr; gap: 7mm; }}
table {{ border-collapse: collapse; width: 100%; }}
td {{ font-size: 8.4pt; line-height: 1.32; padding: 1.55mm 2mm; border-bottom: .25mm solid #e2ded2; vertical-align: top; }}
td.k {{ font-weight: 700; width: 31%; color: #3d4a10; }}
.app {{ border: .35mm solid #A5C715; border-radius: 3.5mm; padding: 3mm 3.5mm; margin-bottom: 2.6mm; }}
.app b {{ font-size: 10pt; display: block; }}
.app .use {{ font-size: 8.6pt; color: #3d4a10; font-weight: 700; margin-top: .6mm; }}
.app .how {{ font-size: 7.8pt; color: #555a4f; margin-top: .8mm; }}
.box {{ background: #F2EFE6; border-radius: 3.5mm; padding: 3.5mm; margin-top: 3mm; font-size: 8.6pt; line-height: 1.4; }}
.box ul {{ margin: 1mm 0 0; padding-left: 4.5mm; }}
.qr {{ display: flex; gap: 3mm; align-items: center; margin-top: 3mm; font-size: 8pt; }}
.qr svg {{ width: 21mm; height: 21mm; }}
.cover {{ background: #0B0E0A; color: #F2EFE6; }}
.cover .in {{ padding: 20mm 16mm; }}
.cover h1 {{ font-size: 38pt; color: #F2EFE6; margin-top: 16mm; }}
.cover h1 span {{ color: #A5C715; }}
.cover p {{ font-size: 12pt; line-height: 1.5; color: #d9dccd; max-width: 150mm; }}
.cgrid {{ display: grid; grid-template-columns: repeat(4, 1fr); gap: 4mm; margin-top: 10mm; }}
.cgrid div {{ background: #F2EFE6; border-radius: 4mm; height: 50mm; display: flex; flex-direction: column; align-items: center; justify-content: center; padding: 3mm; }}
.cgrid img {{ max-width: 100%; max-height: 40mm; object-fit: contain; mix-blend-mode: multiply; }}
.cgrid span {{ color: #0B0E0A; font-size: 8pt; font-weight: 700; margin-top: 2mm; text-align: center; }}
.applist {{ display: grid; grid-template-columns: 1fr 1fr; gap: 3mm; }}
.applist .app {{ border-color: #3b4a12; color: #F2EFE6; }}
.applist .app .use {{ color: #A5C715; }}
.stats {{ display: grid; grid-template-columns: repeat(4, 1fr); gap: 3mm; margin: 4mm 0 5mm; }}
.st {{ background: #0B0E0A; border-radius: 4mm; padding: 4mm; }}
.st b {{ display: block; color: #A5C715; font-size: 17pt; line-height: 1.05; font-weight: 800; }}
.st span {{ display: block; color: #d9dccd; font-size: 8.5pt; margin-top: 1.5mm; }}
.feats {{ display: grid; grid-template-columns: 1fr 1fr; gap: 3.5mm; }}
.ft {{ border: .35mm solid #e2ded2; border-radius: 4mm; padding: 4mm; background: #fbfaf6; }}
.ft i {{ display: flex; align-items: center; justify-content: center; width: 10mm; height: 10mm; border-radius: 2.8mm; background: #A5C715; margin-bottom: 2mm; }}
.ft i svg {{ width: 6.5mm; height: 6.5mm; }}
.ft b {{ font-size: 10.5pt; display: block; }}
.ft p {{ font-size: 8.6pt; line-height: 1.42; margin: 1.2mm 0 0; color: #3a3d35; }}
.prices td {{ color: #F2EFE6; border-bottom-color: #2c3125; font-size: 9.5pt; }}
"""


def foot(left, right):
    return f'<div class="foot"><span>{left}</span><span>{right}</span></div>'


def band(tag):
    return f'<div class="band"><img class="logo" src="{uri(V2 / "logo-on-dark.png")}"><span class="tag">{e(tag)}</span></div>'


def product_pages(p):
    hero = V2 / (p['hero'] + '.jpg')
    hl = ''.join(f'<li>{e(h)}</li>' for h in p['highlights'])
    venues = ''.join(f'<div class="v"><i><img src="{uri(V2 / "icons" / (k + ".png"))}"></i>{e(n)}</div>' for k, n in VENUES)
    note = f'<p class="lede" style="font-size:9pt;color:#6b6f64;margin-top:-3mm">{e(p["photoNote"])}</p>' if p.get('photoNote') else ''
    url = f'{SITE}/hardware/{p["slug"]}'
    page1 = f"""<section class="page">{band(CAT[p['cat']] + ' · ' + p['sku'])}
<div class="wrap">
  <p class="eyebrow">Runs {e(p['runs'])}</p>
  <h1>{e(p['name'])}</h1>
  <p class="lede">{e(p['headline'])}</p>{note}
  <div class="hero"><img src="{uri(hero)}"></div>
  <div class="row">
    <div class="price"><b>{gbp(p['price'])}</b><span>ex VAT · {gbp2(p['price'] * 1.2)} inc VAT</span>
      <span class="stock">In stock in the UK<br>Free UK delivery</span></div>
    <ul class="hl">{hl}</ul>
  </div>
</div>
<div class="venues"><h3>Made for</h3><div class="vrow">{venues}</div></div>
{foot('Vesopa Software Ltd · vesopaepos.com', e(url.replace('https://', '')))}
</section>"""
    shots = [V2 / 'hw' / f"{p['sku'].lower()}-{i}.webp" for i in range(2, p['photos'] + 1)][:4]
    gal = ''.join(f'<div><img src="{uri(s)}"></div>' for s in shots)
    stats = ''.join(f'<div class="st"><b>{e(a)}</b><span>{e(b)}</span></div>' for a, b in p.get('stats', []))
    feats = ''.join(
        f'<div class="ft"><i><svg viewBox="0 0 24 24" fill="none" stroke="#0B0E0A" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">{ICONS.get(f["icon"], "")}</svg></i>'
        f'<b>{e(f["title"])}</b><p>{e(f["text"])}</p></div>' for f in p.get('features', []))
    page_f = f"""<section class="page">{band('Features')}
<div class="wrap">
  <h1 style="font-size:20pt">{e(p['name'])}</h1>
  <div class="stats">{stats}</div>
  <div class="feats">{feats}</div>
  {('<div class="gal" style="margin-top:6mm">' + gal + '</div>') if gal else ''}
</div>
{foot('Vesopa Software Ltd · vesopaepos.com', e(p['name']))}
</section>""" if p.get('features') else ''
    rows = ''.join(f'<tr><td class="k">{e(k)}</td><td>{e(v)}</td></tr>' for k, v in p['specs'])
    apps = ''.join(f'<div class="app"><b>{e(a["name"])}</b><div class="use">{e(a["use"])}</div>'
                   f'<div class="how">{e(a["platform"])} · {e(a["link"].replace("https://", ""))}</div></div>'
                   for a in APPS['per'].get(p['sku'], []))
    box = ''.join(f'<li>{e(b)}</li>' for b in p.get('inBox', []))
    page2 = f"""<section class="page">{band('Specification')}
<div class="wrap">
  {('<div class="gal">' + gal + '</div>') if gal and not page_f else ''}
  <div class="two">
    <div class="sec"><h3>Specification</h3><table>{rows}</table></div>
    <div class="sec"><h3>Runs Vesopa</h3>{apps}
      <div class="box"><b>What you get</b><ul>{box}</ul></div>
      <div class="box"><b>Delivery, warranty, returns</b><br>Free UK delivery in 1 to 3 working days, set up with you by Vesopa.
      12-month warranty, supported by Vesopa. Unused hardware can be returned within 14 days of delivery.</div>
      <div class="qr">{qr_svg(url)}<span><b>Order online</b><br>{e(url.replace('https://', ''))}<br>info@vesopa.com · +44 7501 928043</span></div>
    </div>
  </div>
</div>
{foot('Vesopa Software Ltd · Baglan Innovation Centre, Port Talbot SA12 7AX', e(p['name']))}
</section>"""
    return page1 + page_f + page2


def cover():
    tiles = ''.join(f'<div><img src="{uri(V2 / (p["hero"] + ".jpg"))}"><span>{e(p["name"])}</span></div>' for p in DATA['products'])
    return f"""<section class="page cover"><div class="in">
<img src="{uri(V2 / 'logo-on-dark.png')}" style="height:13mm">
<h1>The kit behind the counter,<br><span>ready to trade.</span></h1>
<p>Tills, kitchen screens, printers, a scanner and a self-service kiosk. Every device arrives with Vesopa installed,
set up with you and supported by us. All in stock in the UK, free UK delivery, 12-month warranty.</p>
<div class="cgrid">{tiles}</div>
</div>{foot('Vesopa Software Ltd', 'vesopaepos.com/hardware').replace('class="foot"', 'class="foot" style="color:#9aa08c;border-color:#2c3125"')}</section>"""


def back():
    prices = ''.join(f'<tr><td><b>{e(p["name"])}</b></td><td>{gbp(p["price"])} ex VAT</td><td>{gbp2(p["price"] * 1.2)} inc VAT</td></tr>' for p in DATA['products'])
    apps = ''.join(f'<div class="app"><b>{e(a["name"])}</b><div class="use">{e(a["platform"])}</div><div class="how" style="color:#c9cfba">{e(a["what"])}</div></div>' for a in APPS['all'])
    return f"""<section class="page cover"><div class="in">
<img src="{uri(V2 / 'logo-on-dark.png')}" style="height:10mm">
<h1 style="font-size:24pt;margin-top:10mm">Every Vesopa app, <span>one sign-in</span></h1>
<div class="applist">{apps}</div>
<h1 style="font-size:20pt;margin-top:8mm">Prices</h1>
<table class="prices">{prices}</table>
<h1 style="font-size:20pt;margin-top:8mm">Talk to us</h1>
<p>info@vesopa.com · +44 7501 928043 · vesopaepos.com/hardware<br>
Vesopa Software Ltd, Baglan Innovation Centre, Central Avenue, Baglan, Port Talbot, SA12 7AX<br>
Try Vesopa EPOS free for 14 days: vesopaepos.com/trial</p>
</div></section>"""


def doc(body, title):
    return f'<!doctype html><html><head><meta charset="utf-8"><title>{e(title)}</title><style>{CSS}</style></head><body>{body}</body></html>'


def render(page, html_text, out, title, subject):
    tmp = SPEC / '_tmp.html'
    tmp.write_text(html_text, encoding='utf-8')
    page.goto(tmp.as_uri(), wait_until='load')
    page.evaluate('document.fonts.ready')
    page.pdf(path=str(out), format='A4', print_background=True, prefer_css_page_size=True)
    tmp.unlink()
    d = pymupdf.open(out)
    d.set_metadata({'title': title, 'author': 'Vesopa Software Ltd', 'subject': subject, 'creator': 'Vesopa', 'producer': 'Vesopa'})
    # Chromium keeps the photos at full size: bring them to print resolution so the PDFs fit email and WhatsApp.
    d.rewrite_images(dpi_threshold=220, dpi_target=200, quality=82, lossy=True, lossless=True, bitonal=False, color=True, gray=True)
    d.save(str(out) + '.tmp', garbage=4, deflate=True, deflate_images=True)
    d.close()
    os.replace(str(out) + '.tmp', out)
    print(out.relative_to(ROOT), os.path.getsize(out) // 1024, 'KB')


with sync_playwright() as pw:
    b = pw.chromium.launch()
    page = b.new_page()
    for p in DATA['products']:
        render(page, doc(product_pages(p), p['name']), SPEC / f"{p['slug']}.pdf", f"{p['name']} · Vesopa", f"{p['name']} ({p['sku']}) spec sheet")
    body = cover() + ''.join(product_pages(p) for p in DATA['products']) + back()
    render(page, doc(body, 'Vesopa EPOS Hardware'), V2 / 'Vesopa-EPOS-Hardware-Brochure.pdf', 'Vesopa EPOS Hardware', 'Tills, kitchen screens, printers, scanners and kiosks')
    b.close()
