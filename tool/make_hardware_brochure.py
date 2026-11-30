"""The hardware brochure (vesopa_web/public/assets/v2/Vesopa-EPOS-Hardware-Brochure.pdf),
built from vesopa_web/src/hardware-products.json so it always matches the website.

    python -I tool/make_hardware_brochure.py

A4: a cover, one page per product (main photo, price, highlights, specification),
and a back page with delivery, warranty and contact. No supplier name or cost.
"""
import html
import json
import os

import pymupdf

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB = os.path.join(ROOT, 'vesopa_web')
DATA = json.load(open(os.path.join(WEB, 'src', 'hardware-products.json'), encoding='utf-8'))
PUB = os.path.join(WEB, 'public')
OUT = os.path.join(PUB, 'assets', 'v2', 'Vesopa-EPOS-Hardware-Brochure.pdf')

INK, LIME, CREAM = '#0B0E0A', '#A5C715', '#F2EFE6'
W, H = pymupdf.paper_size('a4')
M = 42
CSS = f"""
* {{ font-family: sans-serif; }}
body {{ color: {INK}; }}
h1 {{ font-size: 30px; margin: 0 0 4px 0; }}
h2 {{ font-size: 13px; color: #5E7A0E; text-transform: uppercase; letter-spacing: 1px; margin: 0 0 6px 0; }}
p {{ font-size: 11.5px; line-height: 1.45; margin: 0 0 8px 0; }}
.price {{ font-size: 24px; font-weight: bold; }}
.vat {{ font-size: 11px; color: #555; }}
.stock {{ font-size: 10.5px; color: #3f5a00; font-weight: bold; }}
ul {{ margin: 0; padding-left: 14px; }}
li {{ font-size: 11px; line-height: 1.45; margin-bottom: 3px; }}
table {{ border-collapse: collapse; width: 100%; }}
td {{ font-size: 9.5px; line-height: 1.35; padding: 3.5px 6px; border-bottom: 0.5px solid #d8d4c8; vertical-align: top; }}
td.k {{ font-weight: bold; width: 30%; }}
"""
e = html.escape
gbp = lambda n: '£{:,.2f}'.format(n)

doc = pymupdf.open()

# Cover.
pg = doc.new_page(width=W, height=H)
pg.draw_rect(pg.rect, color=None, fill=pymupdf.utils.getColor('black'))
pg.draw_rect(pymupdf.Rect(0, 0, W, H), color=None, fill=tuple(int(INK[i:i + 2], 16) / 255 for i in (1, 3, 5)))
pg.insert_image(pymupdf.Rect(M, 70, M + 190, 120), filename=os.path.join(PUB, 'assets', 'v2', 'logo-on-dark.png'), keep_proportion=True)
pg.insert_htmlbox(pymupdf.Rect(M, 150, W - M, 330), f"""
<h1 style="color:{CREAM};font-size:40px">The kit behind the counter,<br><span style="color:{LIME}">ready to trade.</span></h1>
<p style="color:{CREAM};font-size:13px">Tills, kitchen screens, printers, scanners and a self-service kiosk.
Every device arrives with Vesopa installed, set up with you and supported by us.
All in stock in the UK, free UK delivery, 12-month warranty.</p>""", css=CSS)
heroes = [p for p in DATA['products'] if p['cat'] in ('till', 'kitchen', 'kiosk')][:4]
cw = (W - 2 * M - 30) / 2
for i, p in enumerate(heroes):
    x = M + (i % 2) * (cw + 30)
    y = 360 + (i // 2) * 215
    pg.draw_rect(pymupdf.Rect(x, y, x + cw, y + 195), color=None, fill=(1, 1, 1), radius=0.06)
    pg.insert_image(pymupdf.Rect(x + 12, y + 10, x + cw - 12, y + 160), filename=os.path.join(PUB, 'assets', 'v2', p['hero'] + '.jpg'), keep_proportion=True)
    pg.insert_htmlbox(pymupdf.Rect(x + 12, y + 163, x + cw - 12, y + 192), f"<p style='font-size:10.5px;font-weight:bold;text-align:center'>{e(p['name'])}</p>", css=CSS)
pg.insert_htmlbox(pymupdf.Rect(M, H - 60, W - M, H - 30), f"<p style='color:{CREAM};font-size:10px'>vesopaepos.com/hardware · Vesopa Software Ltd</p>", css=CSS)

# One page per product.
for p in DATA['products']:
    pg = doc.new_page(width=W, height=H)
    pg.draw_rect(pymupdf.Rect(0, 0, W, 12), color=None, fill=(0.647, 0.78, 0.082))
    img_r = pymupdf.Rect(M, 40, M + 250, 290)
    pg.insert_image(img_r, filename=os.path.join(PUB, 'assets', 'v2', p['hero'] + '.jpg'), keep_proportion=True)
    hl = ''.join(f'<li>{e(h)}</li>' for h in p['highlights'])
    note = f"<p style='font-size:9.5px;color:#555'>{e(p['photoNote'])}</p>" if p.get('photoNote') else ''
    pg.insert_htmlbox(pymupdf.Rect(M + 270, 40, W - M, 300), f"""
<h2>{e({'till': 'Till', 'kitchen': 'Kitchen screen', 'printer': 'Printer', 'scanner': 'Scanner', 'kiosk': 'Kiosk'}[p['cat']])} · model {e(p['sku'])}</h2>
<h1 style="font-size:22px">{e(p['name'])}</h1>
<p><span class="price">{gbp(p['price'])}</span> <span class="vat">ex VAT · {gbp(p['price'] * 1.2)} inc VAT</span></p>
<p class="stock">In stock in the UK · free UK delivery · runs {e(p['runs'])}</p>
<p>{e(p['headline'])}</p>{note}""", css=CSS)
    pg.insert_htmlbox(pymupdf.Rect(M, 305, W - M, 395), f"<h2>Why it works</h2><ul>{hl}</ul>", css=CSS)
    rows = ''.join(f"<p style='font-size:9.5px;margin:0 0 3px 0'><b>{e(k)}:</b> {e(v)}</p>" for k, v in p['specs'])
    box = ''.join(f'<li>{e(b)}</li>' for b in p.get('inBox', []))
    pg.insert_htmlbox(pymupdf.Rect(M, 400, W - M, H - 50), f"<h2>Specification</h2>{rows}"
                      + (f"<h2 style='margin-top:10px'>What you get</h2><ul>{box}</ul>" if box else ''), css=CSS, scale_low=0.6)
    pg.insert_htmlbox(pymupdf.Rect(M, H - 36, W - M, H - 18), f"<p style='font-size:9px;color:#777'>vesopaepos.com/hardware/{e(p['slug'])}</p>", css=CSS)

# Back page.
pg = doc.new_page(width=W, height=H)
pg.draw_rect(pg.rect, color=None, fill=tuple(int(INK[i:i + 2], 16) / 255 for i in (1, 3, 5)))
price_rows = ''.join(f"<p style='color:{CREAM};margin:0 0 5px 0'><b>{e(p['name'])}</b>: {gbp(p['price'])} ex VAT · {gbp(p['price'] * 1.2)} inc VAT</p>" for p in DATA['products'])
pg.insert_htmlbox(pymupdf.Rect(M, 70, W - M, H - 60), f"""
<h1 style="color:{LIME}">Prices</h1>
{price_rows}
<h1 style="color:{LIME};margin-top:26px">Delivery, warranty and returns</h1>
<p style="color:{CREAM}">Everything is in stock in the UK and delivered free, usually within 1 to 3 working days, with Vesopa installed and set up with you.
12-month warranty, supported by Vesopa. Unused hardware can be returned within 14 days of delivery (vesopaepos.com/refund).
Card machines come from Dojo, Teya or Barclaycard on your own merchant account.</p>
<h1 style="color:{LIME};margin-top:26px">Talk to us</h1>
<p style="color:{CREAM};font-size:13px">vesopaepos.com/hardware<br>info@vesopa.com · +44 7501 928043<br>
Vesopa Software Ltd, Baglan Innovation Centre, Central Avenue, Baglan, Port Talbot, SA12 7AX</p>
<p style="color:{CREAM};font-size:13px;margin-top:14px">Try Vesopa EPOS free for 30 days: vesopaepos.com/trial</p>""", css=CSS)

doc.set_metadata({'title': 'Vesopa EPOS Hardware', 'author': 'Vesopa Software Ltd', 'subject': 'Tills, kitchen screens, printers, scanners and kiosks'})
for i, pg in enumerate(doc):
    if i in (0, len(doc) - 1):
        continue
for p_i, p in enumerate(DATA['products'], start=1):
    doc[p_i].insert_link({'kind': pymupdf.LINK_URI, 'from': pymupdf.Rect(M, H - 36, W - M, H - 18), 'uri': f"https://vesopaepos.com/hardware/{p['slug']}"})
doc.save(OUT, garbage=4, deflate=True)
print(OUT, len(doc), 'pages', os.path.getsize(OUT) // 1024, 'KB')
