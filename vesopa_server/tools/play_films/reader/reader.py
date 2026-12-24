"""The Vesopa Reader's picture and film on play.vesopa.com (home/reader.webp, .mp4).

    node tools/play_films/reader/build.mjs <design folder> <node libs> <work>
    python tools/play_films/reader/reader.py <counter photograph> <work> [--try]

The counter is a generated photograph with nothing on it; the reader is its real
3D design (film.js), lit from where the photograph's lamp is. The film: the waves
light one after the other, the line answers brighter, and all goes quiet again.
"""
import base64
import pathlib
import sys

import cv2
import numpy as np
from PIL import Image
from playwright.sync_api import sync_playwright

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import make  # noqa: E402  encode() and FPS, as the other films

OUT = HERE.parents[2] / 'public' / 'play-assets' / 'home'
BOX = (300, 170, 2060, 1434)  # the part of the 2400 x 1792 photograph that is shown
SECONDS = 6
LIME = np.float32([21, 199, 165]) / 255  # A5C715, blue first
# How the reader lies: pixels a millimetre and place at 1400 wide, degrees.
SHOT = dict(mm=6.0, at=[640, 545], turn=14, down=55, light=[-0.5, 0.62, 0.62], soft=0.16, env=0.42, key=1.7, dome=0.35, warm=0xffe6c6, shade=0.8)


def lin(x):
    return np.where(x <= 0.04045, x / 12.92, ((x + 0.055) / 1.055) ** 2.4).astype(np.float32)


def srgb(x):
    x = np.clip(x, 0, 1)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * x ** (1 / 2.4) - 0.055)


def layers(work, w, h, passes):
    k = w / 1400
    o = dict(SHOT, w=w, h=h, passes=passes, mm=SHOT['mm'] * k, at=[v * k for v in SHOT['at']])
    with sync_playwright() as p:
        b = p.chromium.launch(args=['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'])
        g = b.new_page()
        g.set_default_timeout(0)
        g.on('pageerror', lambda e: print('ERR', e, flush=True))
        g.goto((work / 'film.html').as_uri())
        g.wait_for_function('window.ready')
        r = g.evaluate('o => renderReader(o)', o)
        b.close()
    png = lambda u: cv2.imdecode(np.frombuffer(base64.b64decode(u.split(',')[1]), np.uint8), cv2.IMREAD_UNCHANGED).astype(np.float32) / 255
    return png(r['reader']), png(r['shadow'])[..., :3].mean(2), [png(m)[..., 0] for m in r['masks']]


class Scene:
    def __init__(self, photo, work, w, passes):
        x0, y0, x1, y1 = BOX
        h = round((y1 - y0) * w / (x1 - x0) / 2) * 2
        room = lin(cv2.resize(cv2.imread(str(photo))[y0:y1, x0:x1], (w, h), interpolation=cv2.INTER_AREA).astype(np.float32) / 255)
        reader, shadow, masks = layers(work, w, h, passes)
        a = reader[..., 3:]
        shade = np.clip(shadow / np.percentile(shadow, 90), 0, 1)[..., None]
        self.wood = room * shade
        self.base = self.wood * (1 - a) + lin(reader[..., :3]) * a
        self.lamps = []
        for m in masks:  # the light itself, its glow in the air, and what it throws on the wood
            near, wide = cv2.GaussianBlur(m, (0, 0), w * 0.008), cv2.GaussianBlur(m, (0, 0), w * 0.045)
            self.lamps.append((m[..., None] * lin(np.float32([0.16, 0.93, 0.79])), (near * 0.24 + wide * 0.2)[..., None] * lin(LIME), wide[..., None] * (1 - a) * 1.5 * lin(LIME)))
        self.shape = (h, w)

    def at(self, power):
        out = self.base.copy()
        for (core, glow, spill), p in zip(self.lamps, power):
            out += core * p + glow * p + self.wood * spill * p * 9
        return srgb(out) * 255


def power(t):
    """How bright each light is, t from 0 to 1: four waves, the line, the battery. The end meets the beginning."""
    hump = lambda a, up, stay, down: float(np.clip((t - a) / up, 0, 1) * np.clip((a + up + stay + down - t) / down, 0, 1))
    ease = lambda x: x * x * (3 - 2 * x)
    waves = [0.42 + 0.5 * ease(hump(0.10 + 0.075 * i, 0.09, 0.30 - 0.05 * i, 0.22)) for i in range(4)]
    return waves + [0.5 + 0.7 * ease(hump(0.44, 0.06, 0.14, 0.24)), 0.62]


if __name__ == '__main__':
    photo, work = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]).resolve()
    if '--try' in sys.argv:
        s = Scene(photo, work, 700, 10)
        cv2.imwrite(str(work / 'try.png'), np.hstack([s.at(power(0)), s.at(power(0.5))]))
        sys.exit()
    big = Scene(photo, work, 1400, 64)
    Image.fromarray(np.clip(big.at(power(0)), 0, 255).astype(np.uint8)[..., ::-1]).save(OUT / 'reader.webp', 'WEBP', quality=80, method=6)
    h, w = big.shape
    n = SECONDS * make.FPS
    size = (1200, round(h * 1200 / w / 2) * 2)
    make.encode(OUT / 'reader.mp4', size, (cv2.resize(big.at(power(f / n)).astype(np.float32), size, interpolation=cv2.INTER_AREA) for f in range(n)), 24)
    print(size, SECONDS, 's', (OUT / 'reader.mp4').stat().st_size // 1024, 'KB', (OUT / 'reader.webp').stat().st_size // 1024, 'KB still')
