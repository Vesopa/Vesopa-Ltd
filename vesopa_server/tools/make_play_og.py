"""The pictures a shared link to play.vesopa.com shows, 1200 x 630, English and
Welsh: python tools/make_play_og.py. The photographs are the page's own.
"""
import base64
import pathlib
import sys

from playwright.sync_api import sync_playwright

R = str(pathlib.Path(__file__).resolve().parents[1] / 'public' / 'play-assets').replace('\\', '/') + '/'
d=lambda p,m:f'data:{m};base64,'+base64.b64encode(open(p,'rb').read()).decode()
hero=d(R+'home/hero.webp','image/webp'); mark=d(R+'brand/logo-mark.svg','image/svg+xml'); wm=d(R+'brand/vesopa-wordmark-on-dark.svg','image/svg+xml'); alexa=d(R+'alexa-logo.png','image/png'); bell=d(R+'home/bell.webp','image/webp')
CSS=f"@import url('https://fonts.googleapis.com/css2?family=Archivo:wdth,wght@100..125,400..800&display=block');*{{box-sizing:border-box}}body{{margin:0;width:1200px;height:630px;position:relative;overflow:hidden;font-family:Archivo;color:#F2EFE6;background:#0B0E0A}}h1{{margin:0;font-size:74px;line-height:1.02;font-weight:800;font-stretch:112%;letter-spacing:-.02em}}.b{{display:flex;align-items:flex-end;gap:14px;font-weight:800;font-size:38px;line-height:.85;color:#A5C715}}.b img{{height:35px}}.u{{font-size:26px;font-weight:600;color:#C9CABF}}"
def home(h): return f'<style>{CSS}</style><img src="{hero}" style="position:absolute;right:-330px;top:-40px;height:720px"><div style="position:absolute;inset:0;background:linear-gradient(90deg,#0B0E0A 0 38%,rgba(11,14,10,.55) 52%,rgba(11,14,10,0) 66%)"></div><div style="position:absolute;left:64px;top:60px;bottom:58px;display:flex;flex-direction:column;justify-content:space-between"><img src="{mark}" width="188" height="188" style="margin:-16px"><h1>{h}</h1><div class="b"><img src="{wm}">Play</div></div>'
def al(h): return f'<style>{CSS}</style><img src="{bell}" style="position:absolute;right:0;top:0;width:620px;height:630px;object-fit:cover"><div style="position:absolute;left:0;top:0;bottom:0;width:640px;background:#0B0E0A;padding:60px 40px 58px 64px;display:flex;flex-direction:column;justify-content:space-between"><div style="display:flex;align-items:center;gap:22px"><img src="{mark}" width="150" height="150" style="margin:-12px"><i style="width:46px;height:5px;background:#A5C715"></i><img src="{alexa}" width="118" height="118" style="border-radius:28px;background:#fff"></div><h1 style="font-size:66px">{h}</h1><div class="b"><img src="{wm}">Play</div></div>'
with sync_playwright() as p:
    b=p.chromium.launch(**({'channel': 'chrome'} if sys.platform == 'win32' else {})); g=b.new_page(viewport={'width':1200,'height':630})
    for n,x in [('og',home('Music and<br>screens for<br>your venue')),('og-cy',home("Cerddoriaeth<br>a sgriniau<br>i'ch lleoliad")),('og-alexa',al('Put your venue<br>on an Echo')),('og-alexa-cy',al('Rhowch eich<br>lleoliad ar Echo'))]:
        g.set_content(x, wait_until='networkidle'); g.wait_for_timeout(400); g.evaluate('document.fonts.ready'); g.screenshot(path=R+f'home/{n}.jpg',type='jpeg',quality=86)
    b.close()
