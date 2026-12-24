"""The home page's short films (public/play-assets/home/*.mp4) and the stills
they start from: python tools/play_films/make.py <folder of the photographs> [name ...]

The photographs are AI rooms with every screen left black (see
public/play-assets/README.md). Into them go our real screens, moving, from
shoot.py, and then small life made here from the photograph itself: steam, a
fire, leaves, the light on the round speaker. No picture tool touches a screen.

Every film loops without a join: the camera stands still, because a drift, however
small, comes back a little softer than it left and the join then blinks. None has
a sound track, so no phone can take it for something playing. The first frame is also the still, so the page
does not move when the film starts. Needs node, and
pip install playwright imageio-ffmpeg opencv-python-headless pillow.
"""
import io
import pathlib
import subprocess
import sys

import cv2
import imageio_ffmpeg
import numpy as np
from PIL import Image
from playwright.sync_api import sync_playwright

import shoot

OUT = pathlib.Path(__file__).resolve().parents[2] / 'public' / 'play-assets' / 'home'
FPS = shoot.FPS
TAU = 2 * np.pi
cv2.setNumThreads(2)


def grid(h, w):
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    return x, y


def blob(shape, cx, cy, rx, ry):
    x, y = grid(*shape)
    return np.exp(-(((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2))


def noise(shape, size, seed):
    r = np.random.default_rng(seed).random((max(2, shape[0] // size + 3), max(2, shape[1] // size + 3)), dtype=np.float32)
    return cv2.resize(r, (shape[1], shape[0]), interpolation=cv2.INTER_CUBIC)


def wobble(t, seconds, seed, turns=range(2, 14)):
    """A flicker between about -1 and 1 that comes round again."""
    r = np.random.default_rng(seed)
    v = sum(np.sin(TAU * (k * t / seconds + r.random())) / k ** 0.6 for k in turns)
    return float(v / sum(1 / k ** 0.6 for k in turns)) * 2


class Room:
    """One photograph at the film's size. `box` is the part shown, in photograph pixels."""

    def __init__(self, photo, box, width, quad=None):
        im = cv2.imread(str(photo))
        self.k = width / (box[2] - box[0])
        size = (width, round((box[3] - box[1]) * self.k / 2) * 2)
        self.base = cv2.resize(im[box[1]:box[3], box[0]:box[2]], size, interpolation=cv2.INTER_AREA).astype(np.float32)
        self.shape = self.base.shape[:2]
        self.box = box
        self.quad = quad and np.float32([self.at(x, y) for x, y in quad])
        self._warp = {}

    def at(self, x, y):
        return (x - self.box[0]) * self.k, (y - self.box[1]) * self.k

    def screen(self, png):
        """The room with this screen in it; the same screen is only worked out once."""
        if id(png) in self._warp:
            return self._warp[id(png)]
        s = cv2.imdecode(np.frombuffer(png, np.uint8), cv2.IMREAD_COLOR)
        q = self.quad
        w, h = q[1][0] - q[0][0], q[3][1] - q[0][1]
        need = round(s.shape[1] * h / w)  # the whole screen, on its own background, at the shape of the glass
        if need < s.shape[0]:
            side = round((s.shape[0] * w / h - s.shape[1]) / 2)
            s = cv2.copyMakeBorder(s, 0, 0, side, side, cv2.BORDER_CONSTANT, value=(17, 17, 17))
        else:
            up = (need - s.shape[0]) // 2
            s = cv2.copyMakeBorder(s, up, up, 0, 0, cv2.BORDER_CONSTANT, value=(17, 17, 17))
        S = 3  # drawn large, then made small, so the edges are smooth
        x0, y0 = np.floor(q.min(0)).astype(int) - 3
        x1, y1 = np.ceil(q.max(0)).astype(int) + 3
        m = cv2.getPerspectiveTransform(np.float32([[0, 0], [s.shape[1], 0], [s.shape[1], s.shape[0]], [0, s.shape[0]]]), (q - [x0, y0]).astype(np.float32) * S)
        big = ((x1 - x0) * S, (y1 - y0) * S)
        a = cv2.resize(cv2.warpPerspective(s, m, big, flags=cv2.INTER_AREA if s.shape[1] > big[0] else cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE), (x1 - x0, y1 - y0), interpolation=cv2.INTER_AREA)
        k = cv2.resize(cv2.warpPerspective(np.full(s.shape[:2], 255, np.uint8), m, big, flags=cv2.INTER_LINEAR), (x1 - x0, y1 - y0), interpolation=cv2.INTER_AREA)[..., None] / 255.0
        out = self.base.copy()
        out[y0:y1, x0:x1] = a * k + out[y0:y1, x0:x1] * (1 - k)
        if len(self._warp) > 24:
            self._warp.clear()
        self._warp[id(png)] = out
        return out


class Flow:
    """A picture carried along a path for ever: two copies half a turn apart,
    each faded out while it jumps back."""

    def __init__(self, layer, up, sway, seconds, turns, seed):
        self.layer, self.up, self.sway, self.seconds, self.turns = layer.astype(np.float32), up, sway, seconds, turns
        self.x, self.y = grid(*layer.shape[:2])
        self.curl = noise(layer.shape[:2], 26, seed) * TAU

    def at(self, t):
        out = 0
        for half in (0, 0.5):
            ph = (t / self.seconds * self.turns + half) % 1
            dx = self.sway * np.sin(self.curl + TAU * ph) * (0.3 + ph)
            out = out + cv2.remap(self.layer, self.x + dx, self.y + self.up * (ph - 0.5), cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE) * np.sin(np.pi * ph) ** 2
        return out


def steam_film(seconds, frames, room):
    """The kitchen: orders come and go on the TV, steam rises off the plates."""
    # The wisps in the photograph are lifted off it, and set moving.
    x0, y0 = (int(v) for v in room.at(985, 1036))
    x1, y1 = (int(v) for v in room.at(1580, 1236))
    part = room.base[y0:y1, x0:x1]
    grey = part.mean(2)
    k = max(9, int(34 * room.k)) | 1
    wisp = grey - cv2.morphologyEx(cv2.GaussianBlur(grey, (0, 0), 1), cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k, k)))
    px = lambda x: (x - room.box[0]) * room.k - x0
    py = lambda y: (y - room.box[1]) * room.k - y0
    where = np.zeros(grey.shape, np.float32)
    for x, y, rx, ry in ((1105, 1165, 42, 62), (1290, 1180, 62, 70), (1400, 1130, 78, 100), (1350, 1062, 66, 34)):
        cv2.ellipse(where, (int(px(x)), int(py(y))), (int(rx * room.k), int(ry * room.k)), 0, 0, 360, 1, -1)
    where[int(py(1188)):, int(px(1300)):] = 0  # the food itself stays put
    where[int(py(1192)):, :int(px(1240))] = 0
    where[int(py(1214)):] = 0
    where = cv2.GaussianBlur(where, (0, 0), 2)
    mask = ((wisp > 6) & (where > 0.5)).astype(np.uint8) * 255
    mask = cv2.dilate(mask, np.ones((5, 5), np.uint8))
    clean = cv2.inpaint(part.astype(np.uint8), mask, 7, cv2.INPAINT_TELEA).astype(np.float32)
    layer = cv2.GaussianBlur(np.clip(part - clean, 0, 255), (0, 0), 0.8) * where[..., None]
    h, w = grey.shape
    x, y = grid(h, w)
    fade = np.clip(y / 14, 0, 1)[..., None]
    flow = Flow(layer * 1.5, 78 * room.k, 9 * room.k, seconds, 3, 4)
    # Softer steam of our own over it, tiled so it comes round.
    soft = np.concatenate([cv2.GaussianBlur(noise((h, w), 22, s), (0, 0), 2) for s in (1,)] * 2, 0)
    seam = cv2.GaussianBlur(soft, (0, 0), 5)[h // 2:h // 2 + h]
    plume = sum(blob((h, w), px(a), py(1130), 46 * room.k, 110 * room.k) * b for a, b in ((1105, .5), (1345, 1)))
    for f, png in enumerate(frames):
        t = f / FPS
        out = room.screen(png).copy()
        roll = np.roll(seam, -int(round(h * 2 * t / seconds)), 0)
        mist = (np.clip(roll - 0.45, 0, 1) * 1.6 * plume)[..., None] * np.float32([70, 92, 118])
        out[y0:y1, x0:x1] = clean + (flow.at(t) + mist * 0.55) * fade
        yield out


def light_film(seconds, frames, room):
    """The counter: numbers and bills on the TV, daylight moving on the wall."""
    h, w = room.shape
    x, y = grid(h, w)
    lit = np.exp(-(x / (w * 0.42)) ** 2) * (y < h * 0.86)
    lit = cv2.GaussianBlur(lit, (0, 0), 12)
    q = room.quad.astype(np.int32)
    off = np.ones((h, w), np.float32)
    cv2.rectangle(off, tuple(int(v) for v in q[0] - 14), tuple(int(v) for v in q[2] + 14), 0, -1)
    lit *= cv2.GaussianBlur(off, (0, 0), 6)
    for f, png in enumerate(frames):
        t = f / FPS
        # leaves outside the window: slow bars of shade that come round again
        s = (x * 0.9 + y * 0.35) / w * TAU
        shade = np.sin(s * 1.5 + 0.9 * np.sin(TAU * t / seconds)) * np.sin(y / h * 7 + 0.8 * np.sin(TAU * t / seconds + 1.3) + s) * 0.5 + 0.35 * np.sin(TAU * t / seconds)
        yield room.screen(png) * (1 + 0.20 * lit * shade)[..., None]


def sway(frame, mask, x, y, t, seconds, amount, seed):
    ph = noise(frame.shape[:2], 90, seed) * 2.2
    a = TAU * t / seconds
    dx = amount * mask * (np.sin(2 * a + ph) + 0.45 * np.sin(3 * a + 2 * ph) - np.sin(ph) - 0.45 * np.sin(2 * ph))
    dy = amount * 0.35 * mask * (np.sin(2 * a + ph + 1) - np.sin(ph + 1))
    return cv2.remap(frame, x + dx, y + dy, cv2.INTER_CUBIC, borderMode=cv2.BORDER_REPLICATE)


def fire_film(seconds, _, room):
    """The bar: the fire burns and lights the hearth, the fern moves."""
    h, w = room.shape
    x, y = grid(h, w)
    base = room.base
    fx, fy = room.at(1512, 1210)
    k = room.k
    glass = np.zeros((h, w), np.float32)
    cv2.rectangle(glass, tuple(int(v) for v in room.at(1449, 1166)), tuple(int(v) for v in room.at(1582, 1252)), 1, -1)
    glass = cv2.GaussianBlur(glass, (0, 0), 4)
    glow = blob((h, w), fx, fy + 60 * k, 330 * k, 250 * k)
    ground = blob((h, w), fx, fy + 220 * k, 300 * k, 90 * k)
    r0, r1, c0, c1 = int(fy - 70 * k), int(fy + 70 * k), int(fx - 90 * k), int(fx + 100 * k)
    flames = Flow(base[r0:r1, c0:c1], 34 * k, 8 * k, seconds, 7, 8)
    fern = ((base[..., 1] > base[..., 2] + 6) & (base[..., 1] > base[..., 0] + 10) & (x < room.at(460, 0)[0]) & (y < room.at(0, 1040)[1])).astype(np.float32)
    fern = cv2.GaussianBlur(cv2.dilate(fern, np.ones((9, 9), np.uint8)), (0, 0), 7) * np.clip((room.at(0, 960)[1] - y) / (260 * k), 0, 1)
    speaker = np.ones((h, w), np.float32)
    for f in range(round(seconds * FPS)):
        t = f / FPS
        out = sway(base, fern * speaker, x, y, t, seconds, 2.6 * k / 0.55, 3)
        b = wobble(t, seconds, 5, range(3, 40))
        fire = base.copy()
        fire[r0:r1, c0:c1] = flames.at(t) * (1.5 + 0.45 * b)
        out = out * (1 - glass[..., None]) + fire * glass[..., None]
        slow = wobble(t, seconds, 9, range(2, 18))
        warm = (0.32 + 0.30 * slow) * glow + (0.45 + 0.35 * slow) * ground
        out = out * (1 + warm[..., None] * np.float32([0.25, 0.62, 1.0]))
        yield out


def bell_film(seconds, _, room):
    """The round speaker: its light goes round twice as an order comes in."""
    h, w = room.shape
    x, y = grid(h, w)
    base, k = room.base, room.k
    cx, cy = room.at(1295, 1050)
    ring = (246 * k, 272 * k, -12)
    line = lambda width, a0=0, a1=360: cv2.ellipse(np.zeros((h * 2, w * 2), np.float32), ((int(cx * 32), int(cy * 32))), (int(ring[0] * 32), int(ring[1] * 32)), ring[2], a0, a1, 1, width, cv2.LINE_AA, 4)
    small = lambda a: cv2.resize(a, (w, h), interpolation=cv2.INTER_AREA)
    core = small(line(max(2, round(9 * k * 2))))
    halo = cv2.GaussianBlur(small(line(round(26 * k * 2))), (0, 0), 11 * k)
    wide = cv2.GaussianBlur(small(line(round(60 * k * 2))), (0, 0), 60 * k)
    slate = blob((h, w), cx + 10 * k, cy + 330 * k, 380 * k, 70 * k)
    angle = np.arctan2(y - cy, x - cx)
    # steam off the pans behind, out of focus like they are
    px, py = room.at(860, 700)
    soft = cv2.GaussianBlur(noise((h, w), 46, 6), (0, 0), 9)
    soft = cv2.GaussianBlur(np.concatenate([soft, soft], 0), (0, 0), 9)[h // 2:h // 2 + h]
    plume = blob((h, w), px, py, 130 * k, 190 * k) * (y < room.at(0, 850)[1])
    plume = cv2.GaussianBlur(plume, (0, 0), 8)
    hide = np.zeros((h, w), np.float32)
    cv2.ellipse(hide, (int(cx + 40 * k), int(cy)), (int(330 * k), int(330 * k)), 0, 0, 360, 1, -1)
    plume *= 1 - cv2.GaussianBlur(hide, (0, 0), 3)

    def level(t):
        """Up, round, and away: one new order at 1.5 s."""
        v = 0
        for at, long in ((1.5, 1.5), (3.2, 2.2)):
            s = t - at
            if 0 <= s < long:
                v = max(v, min(1, s / 0.22) * (1 - max(0, (s - 0.3) / (long - 0.3))) ** 1.4)
        return v
    colour = np.float32([255, 205, 90])  # blue-green, as BGR
    for f in range(round(seconds * FPS)):
        t = f / FPS
        out = base.copy()
        roll = np.roll(soft, -int(round(h * t / seconds)), 0)
        out += (np.clip(roll - 0.42, 0, 1) * 150 * plume)[..., None]
        v = level(t)
        if v:
            turn = 0.72 + 0.28 * np.cos(angle - TAU * 0.8 * t)
            glow = core * 1.0 * turn + halo * 0.85 * turn + wide * 0.32
            out = out * (1 - np.clip(core * v * 0.6, 0, 1))[..., None] + (glow * v)[..., None] * colour + (slate * 0.22 * v)[..., None] * colour * (out / 255 + 0.12)
        yield out


def leaves_film(seconds, _, room):
    """The hero's daffodils, stirring by the window."""
    h, w = room.shape
    x, y = grid(h, w)
    b = room.base
    yellow = ((b[..., 2] > b[..., 0] + 34) & (b[..., 1] > b[..., 0] + 22)).astype(np.float32)
    m = cv2.GaussianBlur(cv2.dilate(yellow, np.ones((7, 7), np.uint8)), (0, 0), 5)
    edge = np.minimum.reduce([x, y, w - 1 - x, h - 1 - y])
    m *= np.clip(edge / 40, 0, 1) * np.clip((room.at(0, 712)[1] - y) / (230 * room.k), 0, 1)
    for f in range(round(seconds * FPS)):
        yield sway(b, m, x, y, f / FPS, seconds, 3.4 * room.k, 12)


# The parts of the hero's photograph: the whole picture is hero*.webp; the films lie on top of it.
GLASS = (1455, 745, 2005, 1120)
PANE = [(1475, 763), (1970, 763), (1988, 1098), (1483, 1102)]
FILMS = {
    # name: (photograph, part shown, width, where the screen is, what happens, seconds, crf, still's width)
    'kitchen': ('kitchen.jpg', (560, 150, 2060, 1440), 1080, [(948, 314), (1692, 314), (1688, 726), (951, 726)], steam_film, None, 25, 1200),
    'customer': ('customer.jpg', (700, 160, 2380, 1605), 1080, [(975, 233), (2126, 233), (2121, 888), (979, 888)], light_film, None, 25, 1200),
    'bar': ('bar2.jpg', (0, 60, 2200, 1640), 1200, None, fire_film, 10, 25, 1400),
    'bell': ('bell2.jpg', (500, 300, 2400, 1700), 1080, None, bell_film, 9, 25, 1200),
    'hero-leaves': ('hero.jpg', (2130, 360, 2752, 760), 622, None, leaves_film, 8, 26, None),
    'glass-bill': ('hero.jpg', GLASS, 660, PANE, None, None, 23, None),
    'glass-orders': ('hero.jpg', GLASS, 660, PANE, None, None, 23, 660),
    'glass-song': ('hero.jpg', GLASS, 660, PANE, None, None, 23, 660),
}
SCREEN = {'glass-bill': 'bill', 'glass-orders': 'orders', 'glass-song': 'song'}


def encode(path, size, frames, crf, still=None):
    ff = subprocess.Popen([imageio_ffmpeg.get_ffmpeg_exe(), '-y', '-v', 'error', '-f', 'rawvideo', '-pix_fmt', 'bgr24', '-s', f'{size[0]}x{size[1]}', '-r', str(FPS), '-i', '-', '-an',
                           '-vf', 'scale=out_range=tv:out_color_matrix=bt709,format=yuv420p', '-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709', '-color_range', 'tv',
                           '-c:v', 'libx264', '-profile:v', 'high', '-preset', 'slow', '-threads', '2', '-crf', str(crf), '-g', '9999', '-x264-params', 'scenecut=0:ipratio=1.1', '-map_metadata', '-1', '-movflags', '+faststart', str(path)], stdin=subprocess.PIPE)
    for f, frame in enumerate(frames):
        frame = np.clip(frame, 0, 255).astype(np.uint8)
        if still and f == 0:
            still(frame)
        ff.stdin.write(frame.tobytes())
    ff.stdin.close()
    assert ff.wait() == 0


def make(art, name):
    photo, box, width, quad, happen, seconds, crf, still_width = FILMS[name]
    room, frames = Room(art / photo, box, width, quad), None
    if quad:
        with sync_playwright() as play:
            seconds, frames = shoot.shoot(play, SCREEN.get(name, name))

    def still(_):
        big = Room(art / photo, box, still_width, quad)
        first = next(iter(happen(seconds, frames, big))) if happen else big.screen(frames[0])
        path = OUT / f'{name}.webp'
        Image.fromarray(np.clip(first, 0, 255).astype(np.uint8)[..., ::-1]).save(path, 'WEBP', quality=76, method=6)
    h, w = room.shape
    encode(OUT / f'{name}.mp4', (w, h), happen(seconds, frames, room) if happen else (room.screen(p) for p in frames), crf, still if still_width else None)
    print(name, f'{w}x{h}', seconds, 's', (OUT / f'{name}.mp4').stat().st_size // 1024, 'KB', flush=True)


if __name__ == '__main__':
    for n in sys.argv[2:] or FILMS:
        make(pathlib.Path(sys.argv[1]), n)
