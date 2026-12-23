"""The sounds Vesopa Play makes on an Echo: python tools/make_order_sound.py

order.mp3   two soft bells for a new order
quiet.mp3   one second of nothing, sent between them (src/play_alexa_sounds.js)

Both are 48 kbit/s, 24 kHz mono MP3 with no bit reservoir and no header frame:
Alexa plays that in speech (<audio>), and every frame is 144 bytes and stands
alone, so the server can put one sound after another in a single stream.
"""
import pathlib
import subprocess

import imageio_ffmpeg

OUT = pathlib.Path(__file__).resolve().parent.parent / "public" / "play-assets" / "sounds"
FF = imageio_ffmpeg.get_ffmpeg_exe()


def bell(at, hz):
    t = f"max(t-{at}\\,0)"
    parts = [(1, 0.34, 5), (2.01, 0.13, 7), (3.02, 0.06, 10)]
    return "+".join(f"gte(t\\,{at})*{a}*sin(2*PI*{hz * k:.2f}*{t})*exp(-{d}*{t})" for k, a, d in parts)


def make(name, expr, seconds):
    subprocess.run([FF, "-y", "-loglevel", "error", "-f", "lavfi", "-i", f"aevalsrc={expr}:s=24000:d={seconds}",
                    "-ac", "1", "-ar", "24000", "-c:a", "libmp3lame", "-b:a", "48k", "-reservoir", "0",
                    "-write_xing", "0", "-id3v2_version", "0", "-map_metadata", "-1", str(OUT / name)], check=True)


OUT.mkdir(parents=True, exist_ok=True)
make("order.mp3", bell(0.05, 783.99) + "+" + bell(0.32, 1046.5), 1.6)
make("quiet.mp3", "0", 1)
