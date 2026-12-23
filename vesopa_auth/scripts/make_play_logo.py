"""Vesopa Play's logo: python vesopa_auth/scripts/make_play_logo.py

The owner's rule for app icons (2026-11-04): the same V, the same size, centred,
on a tile, exactly as on Vesopa EPOS's icon; the app's own sign small and
straight beside it. Play's sign is its play button. Writes
play-client-logo.svg and play-client-logo.png (512), used by play-client.js.
"""
import pathlib
import tempfile

from playwright.sync_api import sync_playwright

HERE = pathlib.Path(__file__).resolve().parent
V = ("M52.47,153.42 L42.52,153.42 L60.53,186.51 L70.48,186.51 Z", "M69.92,169.97 L79.87,169.97 L88.87,153.42 L78.92,153.42 Z",
     "M69.92,169.97 L60.91,186.51 L70.86,186.51 L79.87,169.97 Z")


def grad(name, stops, x2=0, y2=1):
    return f'<linearGradient id="{name}" x1="0" y1="0" x2="{x2}" y2="{y2}">' + "".join(
        f'<stop offset="{o}" stop-color="{c}" stop-opacity="{a}"/>' for o, c, a in stops) + "</linearGradient>"


SVG = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><title>Vesopa Play</title><defs>
{grad('main', [(0, '#FFFFFF', 1), (1, '#E3E3E3', 1)])}
{grad('lime', [(0, '#D8F24C', 1), (.5, '#A5C715', 1), (1, '#86A010', 1)])}
{grad('gloss', [(0, '#FFFFFF', .62), (.38, '#FFFFFF', .06), (.39, '#FFFFFF', 0)], 1)}
{grad('bg', [(0, '#1C1C1C', 1), (.55, '#070707', 1), (1, '#000000', 1)])}
{grad('rim', [(0, '#FFFFFF', .38), (.45, '#FFFFFF', 0)])}
<radialGradient id="top" cx=".5" cy="0" r=".75"><stop offset="0" stop-color="#FFFFFF" stop-opacity=".17"/><stop offset="1" stop-color="#FFFFFF" stop-opacity="0"/></radialGradient>
<filter id="glow" x="-80%" y="-80%" width="260%" height="260%"><feGaussianBlur stdDeviation="3.2"/></filter>
<filter id="halo" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="85"/></filter>
<clipPath id="tile"><rect width="1024" height="1024" rx="230"/></clipPath>
<clipPath id="v">{''.join(f'<path d="{d}"/>' for d in V)}</clipPath></defs>
<rect width="1024" height="1024" rx="230" fill="url(#bg)"/><rect width="1024" height="1024" rx="230" fill="url(#top)"/>
<g clip-path="url(#tile)"><circle cx="560" cy="610" r="230" fill="#A5C715" opacity=".20" filter="url(#halo)"/></g>
<rect x="3" y="3" width="1018" height="1018" rx="227" fill="none" stroke="url(#rim)" stroke-width="6"/>
<g transform="translate(-300.78,-1580.74) scale(12.3720)"><path d="{V[2]}" fill="#C6E63A" opacity=".75" filter="url(#glow)"/>
<path d="{V[0]}" fill="url(#main)"/><path d="{V[1]}" fill="url(#main)"/><path d="{V[2]}" fill="url(#lime)"/>
<rect x="42.52" y="153.42" width="46.35" height="33.12" fill="url(#gloss)" clip-path="url(#v)"/></g>
<circle cx="796" cy="782" r="104" fill="url(#main)"/><path d="M766 727 Q766 718 774 723 L858 775 Q866 782 858 789 L774 841 Q766 846 766 837 Z" fill="#070707"/>
</svg>
"""

(HERE / "play-client-logo.svg").write_text(SVG, encoding="utf8", newline="\n")
with sync_playwright() as p, tempfile.TemporaryDirectory():
    b = p.chromium.launch(channel="chrome")
    page = b.new_page(viewport={"width": 512, "height": 512})
    page.set_content(f'<body style="margin:0">{SVG.replace("<svg ", "<svg width=512 height=512 style=display:block ", 1)}')
    page.screenshot(path=str(HERE / "play-client-logo.png"), omit_background=True)
    b.close()
