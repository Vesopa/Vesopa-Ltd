"""The Alexa skill's store page: five pictures (1280 x 800), the film
(1280 x 720, 33 s) and its cover, all drawn from the skill's own screen files.

    python make.py            everything
    python make.py stills     the pictures and the cover
    python make.py film       the film
    python make.py check 5 9  single moments of the film, to look at
    python make.py screen song speakers   whole Echo pages, by their name in screens.js

screens.js writes the screens as the live skill sends them, stage.html draws
them and holds the film's timeline, and this photographs it (Playwright's
Chromium) and encodes it (imageio-ffmpeg). The music is Vesopa's own piano from
go.vesopa.com. Needs node, and `pip install playwright imageio-ffmpeg`.
"""
import pathlib
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

import imageio_ffmpeg
from playwright.sync_api import sync_playwright

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / "media"
MUSIC = HERE.parents[3] / "vesopa_go" / "web" / "site" / "media" / "calm-piano.mp3"
FPS, PARTS = 30, 6


def stage(play, height=720, scale=1):
    page = play.chromium.launch().new_page(viewport={"width": 1280, "height": height}, device_scale_factor=scale)
    page.goto((HERE / "stage.html").as_uri())
    page.evaluate("ready")
    return page


def stills():
    with sync_playwright() as play:
        page = stage(play, 800)
        for name in page.evaluate("stillNames"):
            height = page.evaluate("n => still(n)", name)
            page.wait_for_timeout(60)
            page.screenshot(path=OUT / f"{name}.png", clip={"x": 0, "y": 0, "width": 1280, "height": height})


def part(n):
    """Every PARTS-th stretch of the film, straight into its own encoder."""
    path = OUT / f"part{n}.mp4"
    with sync_playwright() as play:
        page = stage(play)
        frames = round(page.evaluate("filmLength") * FPS)
        a, b = frames * n // PARTS, frames * (n + 1) // PARTS
        ff = subprocess.Popen([imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-v", "error", "-f", "image2pipe", "-c:v", "mjpeg", "-r", str(FPS), "-i", "-",
                               "-vf", "scale=out_range=tv:out_color_matrix=bt709,format=yuv420p", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv",
                               "-c:v", "libx264", "-preset", "medium", "-crf", "16", "-threads", "2", str(path)], stdin=subprocess.PIPE)
        for f in range(a, b):
            page.evaluate("t => seek(t)", f / FPS)
            ff.stdin.write(page.screenshot(type="jpeg", quality=96))
        ff.stdin.close()
        assert ff.wait() == 0
    return path


def film():
    with ThreadPoolExecutor(PARTS) as pool:
        parts = list(pool.map(part, range(PARTS)))
    names = OUT / "parts.txt"
    names.write_text("".join(f"file '{p.name}'\n" for p in parts))
    subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-y", "-v", "error", "-f", "concat", "-i", str(names), "-i", str(MUSIC), "-map", "0:v", "-map", "1:a",
                    "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-af", "afade=t=in:d=0.6,afade=t=out:st=30.4:d=2.6,loudnorm=I=-18:TP=-2", "-ar", "48000", "-shortest",
                    "-movflags", "+faststart", str(OUT / "vesopa-play-alexa.mp4")], check=True)
    for p in [*parts, names]:
        p.unlink()


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    (HERE / "screens.gen.js").write_bytes(subprocess.run(["node", str(HERE / "screens.js")], check=True, capture_output=True).stdout)
    what = sys.argv[1] if len(sys.argv) > 1 else "all"
    if what == "check":
        with sync_playwright() as play:
            page = stage(play)
            for t in sys.argv[2:]:
                page.evaluate("t => seek(t)", float(t))
                page.screenshot(path=OUT / f"check-{t}.png")
    if what == "screen":
        with sync_playwright() as play:
            page = stage(play, 800)
            for name in sys.argv[2:]:
                page.evaluate("n => only(n)", name)
                page.screenshot(path=OUT / f"check-{name}.png")
    if what in ("all", "stills"):
        stills()
    if what in ("all", "film"):
        film()
