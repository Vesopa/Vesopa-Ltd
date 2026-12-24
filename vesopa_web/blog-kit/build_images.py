"""Covers (1600x900) and picture panels for the nine posts, from real screens."""
import base64, io, sys, pathlib
sys.path.append('E:/tools/pylibs')
from concurrent.futures import ThreadPoolExecutor
from PIL import Image
from playwright.sync_api import sync_playwright
HERE = pathlib.Path(__file__).parent; OUT = HERE/'img'; S = pathlib.Path(sys.argv[1])/'shots'
D = pathlib.Path('C:/Users/Pontardawe/develop'); V = D/'Vesopa-Ltd'; W = pathlib.Path('E:/work/welsh-web')
A = W/'vesopa_web/public/assets/v2'
P = V/'PontardaweRFC/store/screenshots/iphone-6.9'; L = V/'LoughorRFC/store/screenshots/android-phone'
G = V/'vesopa_go/store/raw-screens-iphone-6.9'; TV = V/'vesopa_go/store/screenshots/android-tv'

def uri(f, crop=None, w=1500):
    f = pathlib.Path(f)
    if f.suffix == '.svg': return 'data:image/svg+xml;base64,' + base64.b64encode(f.read_bytes()).decode()
    im = Image.open(f); im = im.convert('RGBA' if f.suffix == '.png' else 'RGB')
    if crop: im = im.crop(crop)
    if im.width > w: im = im.resize((w, round(im.height*w/im.width)), Image.LANCZOS)
    b = io.BytesIO(); im.save(b, 'PNG'); return 'data:image/png;base64,' + base64.b64encode(b.getvalue()).decode()
FONT = 'data:font/ttf;base64,' + base64.b64encode((W/'tool/fonts/Archivo.ttf').read_bytes()).decode()
CSS = f"""@font-face{{font-family:Archivo;src:url({FONT});font-weight:100 900}}*{{box-sizing:border-box;margin:0}}
body{{width:1600px;background:#0B0E0A;color:#F2EFE6;font-family:Archivo;overflow:hidden;position:relative}}
.bg{{position:absolute;inset:0;background:radial-gradient(900px 700px at 88% 40%,rgba(165,199,21,.20),transparent 70%),linear-gradient(160deg,#12160f,#0B0E0A 60%)}}
.sl{{position:absolute;left:0;bottom:0;width:100%;height:10px;background:#A5C715}}
.t{{position:absolute;left:84px;top:78px;width:690px}}.t img.w{{height:44px;display:block}}
.k{{margin-top:96px;font-size:26px;font-weight:700;color:#A5C715}}h1{{font-size:78px;line-height:1.02;font-weight:800;letter-spacing:-1.5px;margin-top:20px}}
.lg{{display:inline-flex;align-items:center;background:#fff;border-radius:16px;padding:16px 26px;margin-top:40px;height:84px}}.lg img{{height:44px;max-width:210px;object-fit:contain}}
.ph{{border-radius:44px;border:9px solid #20251c;overflow:hidden;box-shadow:0 40px 90px rgba(0,0,0,.6);background:#000}}.ph img{{display:block;width:100%}}
.win{{border-radius:18px;overflow:hidden;box-shadow:0 40px 90px rgba(0,0,0,.6);border:1px solid #2b3126}}.win img{{display:block;width:100%}}
.abs{{position:absolute}}.row{{position:relative;display:flex;justify-content:center;align-items:center;gap:56px;padding:64px}}"""
mark = uri(A/'logo-on-dark.png')
def cover(k, h, art, logos=()):
    lg = ' '.join(f'<span class=lg><img src="{uri(x)}"></span>' for x in logos)
    return 900, f'<div class=bg></div><div class=t><img class=w src="{mark}"><div class=k>{k}</div><h1>{h}</h1>{lg}</div>{art}<div class=sl></div>'
def ph(src, st, crop=None): return f'<div class="ph abs" style="{st}"><img src="{uri(src,crop,900)}"></div>'
def win(src, st, crop=None): return f'<div class="win abs" style="{st}"><img src="{uri(src,crop)}"></div>'
def panel(srcs, w=400, h=1000): return h, '<div class=bg></div><div class=row style="height:%dpx">%s</div>' % (h, ''.join(f'<div class=ph style="width:{w}px;flex:none"><img src="{uri(s,None,900)}"></div>' for s in srcs))
LG = A/'logos'
N = lambda n: S/f'n-{n}.png'
BOX='left:790px;top:150px;width:960px'
pair = (352, 117, 1248, 1010)
J = {
 'teya-certified-cover': cover('16 December 2026','Certified by Teya', win(D/'teya-certification/01-till-pairing-code.jpg','left:850px;top:120px;width:640px',pair),[LG/'teya.svg']),
 'dojo-counter-cover': cover('12 October 2026','Dojo Pay at Counter: accredited', win(A/'screens/epos-payment.jpg','left:800px;top:190px;width:900px'),[LG/'dojo.png']),
 'dojo-online-cover': cover('20 October 2026','Dojo online checkout: approved', ph(A/'menu-item.jpg','left:890px;top:130px;width:310px')+ph(A/'menu-home.jpg','left:1190px;top:70px;width:340px'),[LG/'dojo.png']),
 'pontardawe-app-cover': cover('6 November 2026','Pontardawe RFC’s app is live', ph(P/'2-news.png','left:880px;top:150px;width:300px')+ph(P/'1-card.png','left:1170px;top:70px;width:350px')),
 'vesopa-go-cover': cover('18 December 2026','Vesopa Go is on Google Play', win(TV/'02-kitchen.png','left:800px;top:120px;width:720px')+ph(G/'01-sale.png','left:1200px;top:230px;width:290px')),
 'stripe-cover': cover('8 November 2026','Stripe joins Dojo and Teya', win(S/'bo-stripe.png','left:820px;top:190px;width:860px',(152,150,1912,860))),
 'google-wallet-cover': cover('17 November 2026','Member cards in Google Wallet', win(S/'bo-wallet.png','left:800px;top:190px;width:900px')),
 'loughor-app-cover': cover('23 November 2026','Loughor RFC’s app is on Google Play', ph(L/'2-news.png','left:860px;top:160px;width:320px')+ph(L/'1-card.png','left:1150px;top:80px;width:380px')),
 'xero-cover': cover('15 December 2026','Daily takings, sent to Xero', win(S/'bo-xero-days.png','left:800px;top:170px;width:900px',(200,600,2520,1716))),
 'reports-cover': cover('22 September 2026','Sales reports in your inbox', win(N('report-schedules'),BOX)),
 'stock-cover': cover('27 September 2026','Know what is on the shelf', win(N('stock'),BOX)),
 'members-cover': cover('4 October 2026','Memberships, on the till you have', win(N('memberships'),BOX)),
 'events-cover': cover('11 October 2026','Sell tickets online, scan at the door', win(N('events'),BOX)),
 'points-cover': cover('22 October 2026','Points worth every penny', win(N('loyalty-schemes'),'left:800px;top:120px;width:800px')+ph(P/'3-activity.png','left:1190px;top:230px;width:300px')),
 'gift-cover': cover('26 October 2026','Sell, top up and spend gift cards', win(N('gift-cards'),BOX)),
 'local-cover': cover('27 October 2026','No internet? Tills keep talking', win(A/'screens/epos-home.jpg','left:800px;top:120px;width:760px')+win(A/'screens/kitchen-home.jpg','left:980px;top:430px;width:640px')),
 'qr-cover': cover('2 November 2026','QR Pay: pay on your own phone', ph(G/'02-pay.png','left:880px;top:170px;width:300px')+ph(G/'03-qr-pay.png','left:1170px;top:80px;width:340px')),
 'ai-cover': cover('9 December 2026','Ask Vesopa AI about your business', win(N('vesopa-ai'),BOX)),
 'bo-cover': cover('10 December 2026','A new back office', win(N('dashboard'),'left:760px;top:130px;width:840px')+ph(S/'m-dashboard.png','left:1220px;top:270px;width:270px')),
 'welsh-cover': cover('22 December 2026','Vesopa now speaks Welsh', win(S/'cy-home.png','left:780px;top:120px;width:860px')+win(N('cy-dashboard'),'left:960px;top:420px;width:700px')),
 'hosting-cover': cover('cloud.vesopa.com','Vesopa Hosting is live', win(S/'c-desk-home.png','left:790px;top:130px;width:860px')+ph(S/'c-phone-home.png','left:1190px;top:260px;width:290px')),
 'mail-cover': cover('mail.vesopa.com','Business email at your own name', win(S/'c-desk-mail.png','left:790px;top:130px;width:860px')+ph(S/'c-phone-mail.png','left:1190px;top:250px;width:290px')),
 'domain-cover': cover('cloud.vesopa.com/domains','Find your domain name', win(S/'c-search.png','left:790px;top:130px;width:860px')+ph(S/'c-phone-search.png','left:1190px;top:250px;width:290px')),
 'n-mail': (900, '<div class=bg></div>'+win(S/'c-desk-mail.png','left:110px;top:90px;width:1060px')+ph(S/'c-phone-mail.png','left:1130px;top:130px;width:330px')),
 'n-qr': panel([G/'02-pay.png',G/'03-qr-pay.png',G/'05-approved.png'],390,1000),
 'n-bo-phone': panel([S/'m-dashboard.png',S/'m-sales-explorer.png',S/'m-stock.png'],390,1000),
 'pontardawe-app-screens': panel([P/'1-card.png',P/'2-news.png',P/'3-activity.png'],380,980),
 'loughor-app-screens': panel([L/'1-card.png',L/'2-news.png',L/'3-activity.png'],430,920),
 'vesopa-go-screens': panel([G/'01-sale.png',G/'02-pay.png',G/'03-qr-pay.png'],390,1000),
 'dojo-online-screens': panel([A/'menu-home.jpg',A/'menu-item.jpg',A/'menu-tables.jpg'],390,1000),
}
DIRECT = {
 'n-hosting': (S/'c-plans.png',None), 'n-mail-plans': (S/'c-mailplans.png',None), 'n-domain': (S/'c-search.png',None),
 'n-reports': (N('report-schedules'),None),
 'n-stock': (N('stock'),None),
 'n-members': (N('memberships'),None),
 'n-events': (N('events'),None),
 'n-points': (N('loyalty-schemes'),None),
 'n-gift': (N('gift-cards'),None),
 'n-local': (N('tables'),None),
 'n-ai': (N('vesopa-ai'),None),
 'n-bo': (N('dashboard'),None),
 'n-stock-takes': (N('stock-takes'),None), 'n-welsh-bo': (N('cy-dashboard'),None), 'n-welsh-site': (S/'cy-home.png',None),

 'teya-pairing-code': (D/'teya-certification/01-till-pairing-code.jpg', pair), 'teya-till-settings': (D/'teya-certification/02-till-settings-teya.jpg',(0,0,1072,345)),
 'epos-payment': (A/'screens/epos-payment.jpg',None), 'card-providers': (S/'bo-cards.png',(152,150,1912,860)),
 'appstore-pontardawe': (S/'appstore-pont.png',None), 'play-pontardawe': (S/'play-pont.png',None), 'play-loughor': (S/'play-lough.png',None), 'play-vesopa-go': (S/'play-go.png',None),
 'tv-kitchen': (TV/'02-kitchen.png',None), 'wallet-designer': (S/'bo-wallet.png',None), 'xero-days': (S/'bo-xero-days.png',(200,600,2520,1716)), 'xero-accounts': (S/'bo-xero.png',None),
}
def run(items):
    with sync_playwright() as p:
        try: b = p.chromium.launch()
        except Exception: b = p.chromium.launch(channel='chrome')
        for n,(h,html) in items:
            pg = b.new_page(viewport={'width':1600,'height':h}); pg.set_content(f'<meta charset=utf-8><style>{CSS}body{{height:{h}px}}</style>{html}'); pg.evaluate('document.fonts.ready'); pg.wait_for_timeout(250)
            Image.open(io.BytesIO(pg.screenshot())).convert('RGB').save(OUT/f'blog-{n}.jpg',quality=86,optimize=True); pg.close()
        b.close()
it=list(J.items())
with ThreadPoolExecutor(2) as ex: list(ex.map(run,[it[::2],it[1::2]]))
for n,(f,c) in DIRECT.items():
    im=Image.open(f).convert('RGB'); im=im.crop(c) if c else im
    if im.width>1600: im=im.resize((1600,round(im.height*1600/im.width)),Image.LANCZOS)
    im.save(OUT/f'blog-{n}.jpg',quality=86,optimize=True)
print(len(list(OUT.glob('*.jpg'))), sum(f.stat().st_size for f in OUT.glob('*.jpg'))//1024,'KB')
