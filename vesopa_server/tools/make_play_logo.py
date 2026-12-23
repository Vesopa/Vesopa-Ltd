"""Vesopa Play's logo, in every shape it is used: python tools/make_play_logo.py

Chosen by the owner, 2026-12-23: "Light running round". The V of Vesopa's apps,
the same size as on every other icon, in a ring whose light runs round it like a
song playing. The light starts and ends on the lines of the V's own arms (LEAN),
so ring and V belong together.

public/play-assets/brand/
  logo.svg               the icon, on its tile
  logo-mark.svg          ring and V alone, for a dark ground
  logo-mark-light.svg    ... for a light one
  logo-small.svg         a thicker ring, for 48 px and less
  logo-animated.svg      once: the light runs in, then the V lights
  logo-playing.svg       goes round and round: something is playing, or loading
  logo.webp, logo.mp4    the same movement as files (transparent; on black)
  icon-*.png, apple-touch-icon.png, favicon.ico, logo-1024.png
vesopa_auth/scripts/play-client-logo.png    for the sign-in page

Nothing moves for people who ask for less motion. The ring is arcs, each with a
gradient along itself, because SVG has no gradient that follows a curve.
"""
import io
import math
import pathlib
import subprocess
import sys
import tempfile

import imageio_ffmpeg
from PIL import Image
from playwright.sync_api import sync_playwright

ROOT = pathlib.Path(__file__).resolve().parents[2]
OUT = ROOT / "vesopa_server" / "public" / "play-assets" / "brand"
V = ("M52.47 153.42H42.52L60.53 186.51h9.95Z", "M69.92 169.97h9.95l9-16.55h-9.95Z", "M69.92 169.97l-9.01 16.54h9.95l9.01-16.54Z")
LEAN = math.degrees(math.atan2(33.09, 18.01))
START, END = 180 - LEAN - 360, LEAN  # from the foot of one arm's line, round to the other's
R = 417

DARK = dict(base="#23231F", low=(35, 35, 31), mid=(122, 148, 14), high=(224, 247, 98), v=("#FFFFFF", "#E3E3E3"))
LIGHT = dict(base="#DCDED1", low=(220, 222, 209), mid=(165, 199, 21), high=(110, 138, 12), v=("#3A3A3A", "#050505"))


def at(r, a):
    return f"{512 + r * math.cos(math.radians(a)):.1f} {512 + r * math.sin(math.radians(a)):.1f}"


def colour(k, look):
    a, b, t = (look["low"], look["mid"], k / .6) if k < .6 else (look["mid"], look["high"], (k - .6) / .4)
    return "#" + "".join(f"{round(x + (y - x) * t):02x}" for x, y in zip(a, b))


def light(look, width, parts=9):
    """The ring's light: (gradients, paths)."""
    grads, paths = "", ""
    turn = (END - START) / parts
    for i in range(parts):
        a, b = START + turn * i, START + turn * (i + 1)
        p, q = at(R, a).split(), at(R, b).split()
        grads += (f'<linearGradient id="r{i}" gradientUnits="userSpaceOnUse" x1="{p[0]}" y1="{p[1]}" x2="{q[0]}" y2="{q[1]}">'
                  f'<stop stop-color="{colour(i / parts, look)}"/><stop offset="1" stop-color="{colour((i + 1) / parts, look)}"/></linearGradient>')
        # Each lies a little over the last, so no hairline shows between them.
        paths += f'<path d="M{at(R, a - (.6 if i else 0))}A{R} {R} 0 0 1 {at(R, b)}" stroke="url(#r{i})" stroke-width="{width}"/>'
    if look is DARK:  # the shine round the brightest end, fading in
        p, q = at(R, END - 80).split(), at(R, END).split()
        grads += (f'<linearGradient id="q" gradientUnits="userSpaceOnUse" x1="{p[0]}" y1="{p[1]}" x2="{q[0]}" y2="{q[1]}">'
                  '<stop stop-color="#C6E63A" stop-opacity="0"/><stop offset="1" stop-color="#C6E63A" stop-opacity=".75"/></linearGradient>'
                  '<filter id="k" filterUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024"><feGaussianBlur stdDeviation="19"/></filter>')
        paths = f'<path d="M{at(R, END - 80)}A{R} {R} 0 0 1 {at(R, END)}" stroke="url(#q)" stroke-width="{width}" filter="url(#k)"/>' + paths
    return grads, paths


def svg(look=DARK, tile="round", width=50, motion=None, scale=1.0, size=None):
    grads, ring = light(look, width)
    stops = lambda *s: "".join(f'<stop offset="{o}" stop-color="{c}"' + (f' stop-opacity="{a}"' if a < 1 else "") + "/>" for o, c, a in s)
    up = 'x1="0" y1="0" x2="0" y2="1"'
    defs = (f'<linearGradient id="m" {up}>{stops((0, look["v"][0], 1), (1, look["v"][1], 1))}</linearGradient>'
            f'<linearGradient id="l" {up}>{stops((0, "#D8F24C", 1), (.5, "#A5C715", 1), (1, "#86A010", 1))}</linearGradient>'
            f'<linearGradient id="s" x1="0" y1="0" x2="1" y2="1">{stops((0, "#FFFFFF", .5), (.38, "#FFFFFF", .05), (.39, "#FFFFFF", 0))}</linearGradient>'
            '<filter id="g" x="-80%" y="-80%" width="260%" height="260%"><feGaussianBlur stdDeviation="3.2"/></filter>'
            f'<clipPath id="v">{"".join(f"<path d={chr(34)}{d}{chr(34)}/>" for d in V)}</clipPath>{grads}')
    ground = ""
    if tile:
        rx = ' rx="230"' if tile == "round" else ""
        defs += (f'<linearGradient id="b" {up}>{stops((0, "#1C1C1C", 1), (.55, "#070707", 1), (1, "#000000", 1))}</linearGradient>'
                 f'<radialGradient id="t" cx=".5" cy="0" r=".75">{stops((0, "#FFFFFF", .17), (1, "#FFFFFF", 0))}</radialGradient>'
                 f'<radialGradient id="h">{stops((0, "#A5C715", .22), (1, "#A5C715", 0))}</radialGradient>')
        ground = f'<path d="M0 0h1024v1024H0z" fill="url(#b)"/><path d="M0 0h1024v1024H0z" fill="url(#t)"/><circle cx="560" cy="600" r="400" fill="url(#h)"/>'
        if tile == "round":
            defs += (f'<clipPath id="c"><rect width="1024" height="1024"{rx}/></clipPath>'
                     f'<linearGradient id="e" {up}>{stops((0, "#FFFFFF", .38), (.45, "#FFFFFF", 0))}</linearGradient>')
            ground = f'<g clip-path="url(#c)">{ground}</g><rect x="3" y="3" width="1018" height="1018" rx="227" fill="none" stroke="url(#e)" stroke-width="6"/>'
    glow = f'<path d="{V[2]}" fill="#C6E63A" opacity=".7" filter="url(#g)"/>' if look is DARK else ""
    dim = f'<path class="dim" d="{V[2]}" fill="#55584F"/>' if motion == "in" else ""
    letter = (f'<g transform="translate(-300.78 -1590.74) scale(12.372)"><g class="lit">{glow}</g><path d="{V[0]}{V[1]}" fill="url(#m)"/>{dim}'
              f'<path class="lit" d="{V[2]}" fill="url(#l)"/><path d="M42.52 153.42h46.35v33.12H42.52z" fill="url(#s)" clip-path="url(#v)"/></g>')
    ring = f'<circle class="base" cx="512" cy="512" r="{R}" stroke="{look["base"]}" stroke-width="{width}"/><g class="run">{ring}</g>'
    style = ""
    if motion:
        style = ".run{transform-origin:512px 512px;" + ({
            "in": "animation:run 1.7s cubic-bezier(.22,.7,.12,1) both}.lit{animation:lit .7s 1.05s ease-out both}@keyframes run{from{transform:rotate(-335deg);opacity:0}18%{opacity:1}}@keyframes lit{from{opacity:0}}",
            "on": "animation:run 3.2s linear infinite}@keyframes run{to{transform:rotate(360deg)}}",
        }[motion]) + "@media(prefers-reduced-motion:reduce){*{animation:none!important}}"
        style = f"<style>{style}</style>"
    art = f'<g fill="none">{ring}</g>{letter}'
    if scale != 1:
        art = f'<g transform="translate({512 * (1 - scale):.1f} {512 * (1 - scale):.1f}) scale({scale})">{art}</g>'
    wh = f' width="{size}" height="{size}"' if size else ""
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"{wh}><title>Vesopa Play</title>{style}<defs>{defs}</defs>{ground}{art}</svg>\n'


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    write = lambda name, s: (OUT / name).write_text(s, encoding="utf8", newline="\n")
    write("logo.svg", svg())
    write("logo-mark.svg", svg(tile=None))
    write("logo-mark-light.svg", svg(LIGHT, tile=None))
    write("logo-small.svg", svg(width=78))
    write("logo-animated.svg", svg(tile=None, motion="in"))
    write("logo-playing.svg", svg(tile=None, motion="on"))
    with sync_playwright() as p, tempfile.TemporaryDirectory() as tmp:
        browser = p.chromium.launch(**({"channel": "chrome"} if sys.platform == "win32" else {}))
        page = browser.new_page()

        def draw(size, **how):
            page.set_viewport_size({"width": size, "height": size})
            page.set_content(f'<body style="margin:0;overflow:hidden">{svg(size=size, **how).replace("<svg ", "<svg style=display:block ", 1)}')

        def shot(size, **how):
            draw(size, **how)
            return Image.open(io.BytesIO(page.screenshot(omit_background=True))).convert("RGBA")

        shot(1024).save(OUT / "logo-1024.png", optimize=True)
        for n in (192, 512):
            shot(n).save(OUT / f"icon-{n}.png", optimize=True)
            # Android crops this one to a shape of its own: everything within the middle 80%.
            shot(n, tile="square", scale=.88).save(OUT / f"icon-maskable-{n}.png", optimize=True)
        shot(180, tile="square", scale=.94).convert("RGB").save(OUT / "apple-touch-icon.png", optimize=True)  # iOS rounds it
        small = {n: shot(n * 4, width=78).resize((n, n), Image.LANCZOS) for n in (16, 32, 48)}
        small[32].save(OUT / "icon-32.png", optimize=True)
        small[48].save(OUT / "favicon.ico", sizes=[(n, n) for n in small], append_images=[small[16], small[32]])
        shot(512).save(ROOT / "vesopa_auth" / "scripts" / "play-client-logo.png", optimize=True)

        def film(size, motion, seconds, fps, **how):
            draw(size, motion=motion, **how)
            for i in range(round(seconds * fps)):
                page.evaluate("t => document.getAnimations().forEach(a => { a.pause(); a.currentTime = t; })", i * 1000 / fps)
                yield Image.open(io.BytesIO(page.screenshot(omit_background=True))).convert("RGBA")

        frames = list(film(256, "in", 1.9, 20, tile=None))
        frames[0].save(OUT / "logo.webp", save_all=True, append_images=frames[1:], duration=[50] * (len(frames) - 1) + [1500], loop=1, quality=72, alpha_quality=80, method=6)
        n = 0
        for part in (film(720, "in", 2, 25, tile="square"), film(720, "on", 3.2, 25, tile="square")):
            for f in part:
                f.convert("RGB").save(f"{tmp}/{n:03}.png", compress_level=1)
                n += 1
        subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-loglevel", "error", "-framerate", "25", "-i", f"{tmp}/%03d.png",
                        "-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(OUT / "logo.mp4")], check=True)
        browser.close()


main()
