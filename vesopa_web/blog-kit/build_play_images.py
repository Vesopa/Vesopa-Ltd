"""The numbered guide pictures for the Vesopa Play post. The numbers are explained in
the post, so one picture serves English and Welsh.

    python build_play_images.py <folder with shots/pl-code.png>
"""
import io, pathlib, sys
HERE = pathlib.Path(__file__).parent
src = (HERE/'build_images.py').read_text('utf-8').split("LG = A/'logos'")[0] + "LG = A/'logos'\n"
exec(compile(src.replace('pathlib.Path(__file__).parent', 'HERE'), 'build_images.py', 'exec'))
OUT = pathlib.Path('C:/Users/Pontardawe/develop/vesopaepos-blogs-2026-12/img')
GO = pathlib.Path('E:/wt/goplay-shots'); PH = pathlib.Path('E:/work/blogs/vesopa_server/public/play-assets/home'); AL = pathlib.Path('E:/work/blogs/vesopa_server/alexa/vesopa-play/store/media')
CSS += """.n{position:absolute;width:78px;height:78px;margin:-39px 0 0 -39px;border-radius:50%;background:#A5C715;color:#0B0E0A;font-weight:800;font-size:46px;display:flex;align-items:center;justify-content:center;border:6px solid #0B0E0A;box-shadow:0 0 0 4px #A5C715,0 12px 30px rgba(0,0,0,.6);z-index:5}
.hi{position:absolute;border:5px solid #A5C715;border-radius:16px;z-index:4}.scr{position:absolute}.scr>.in{border-radius:26px;overflow:hidden;border:8px solid #20251c;box-shadow:0 40px 90px rgba(0,0,0,.6)}.scr img{display:block;width:100%}
.photo{position:absolute;border-radius:26px;overflow:hidden;background-size:cover;background-position:center}"""
def screen(f, x, y, w, marks=(), boxes=(), crop=None):
    im = Image.open(f); iw, ih = (crop[2]-crop[0], crop[3]-crop[1]) if crop else im.size; k = (w-16)/iw
    P = lambda a, b: (8+a*k, 8+b*k)
    m = ''.join('<span class=n style="left:%.0fpx;top:%.0fpx">%s</span>' % (*P(a, b), n) for n, a, b in marks)
    m += ''.join('<span class=hi style="left:%.0fpx;top:%.0fpx;width:%.0fpx;height:%.0fpx"></span>' % (*P(a, b), c*k, d*k) for a, b, c, d in boxes)
    return f'<div class=scr style="left:{x}px;top:{y}px;width:{w}px"><div class=in><img src="{uri(f, crop, 1800)}"></div>{m}</div>'
def photo(f, x, y, w, h, n, pos='center'):
    return f'<div class=photo style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;background-image:url({uri(f)});background-position:{pos}"></div><span class=n style="left:{x+62}px;top:{y+h-62}px">{n}</span>'
BG = '<div class=bg></div>'
J = {
 'play-cover': cover('play.vesopa.com', 'Your orders on a TV or Echo Show', f'<div class="win abs" style="left:800px;top:120px;width:800px;height:640px;background:url({uri(PH/"kitchen.webp")}) center/cover"></div>'),
 'play-overview': (900, BG+photo(PH/'kitchen.webp',60,60,900,780,1,'50% 30%')+photo(PH/'customer.webp',1000,60,540,375,2,'50% 12%')+photo(PH/'hero-small.webp',1000,465,540,375,3)),
 'play-home': (1050, BG+screen(GO/'ipad-landscape-dark.png',130,60,1340,[(1,840,96),(2,850,454),(3,415,120),(4,655,250),(5,160,552)])),
 'play-choose': (1100, BG+screen(GO/'phone-dark.png',250,60,450,[(1,278,520)])+screen(GO/'screens-choose-phone.png',900,60,450,[(2,300,336),(3,300,742)],[(8,712,374,60)])),
 'play-collect': (900, BG+photo(PH/'customer.webp',60,60,1480,780,1,'50% 14%').split('<span')[0]+'<span class=n style="left:230px;top:300px">1</span><span class=n style="left:1400px;top:300px">2</span>'),
 'play-echo': (900, BG+f'<div class=scr style="left:160px;top:50px;width:1280px"><div class=in><img src="{uri(AL/"2-kitchen-orders.png",None,1800)}"></div></div>'),
 'play-code': (900, BG+screen(S/'pl-code.png',130,60,1340,[(1,1140,928),(2,1910,928)])),
 'play-speakers': (1000, BG+screen(GO/'phone-speakers-dark.png',430,40,790,[(1,-32,155),(2,-32,210),(3,-32,274),(4,-32,337)],(),(0,384,390,840))),
}
with sync_playwright() as p:
    try: b = p.chromium.launch()
    except Exception: b = p.chromium.launch(channel='chrome')
    for n, (h, html) in J.items():
        pg = b.new_page(viewport={'width': 1600, 'height': h}); pg.set_content(f'<meta charset=utf-8><style>{CSS}body{{height:{h}px}}</style>{html}'); pg.evaluate('document.fonts.ready'); pg.wait_for_timeout(250)
        Image.open(io.BytesIO(pg.screenshot())).convert('RGB').save(OUT/f'blog-{n}.jpg', quality=86, optimize=True); pg.close()
    b.close()
print('drawn', len(J))
