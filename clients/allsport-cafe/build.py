"""Build the single-file All Sport Catering site: inlines photos/*.webp into
index.src.html as data URIs and writes index.html.

    python3 clients/allsport-cafe/build.py

Photos are Unsplash-licence food photographs (the Vesopa Kitchen banner
sources, vesopa_server/tool/make_kitchen_adverts.py), cropped to leave out the
banner text. They are stand-ins until the café supplies its own.
"""
import base64
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent


def data_uri(name):
    raw = (HERE / "photos" / f"{name}.webp").read_bytes()
    return "data:image/webp;base64," + base64.b64encode(raw).decode()


src = (HERE / "index.src.html").read_text(encoding="utf-8")
out = re.sub(r"\{\{IMG:([a-z0-9-]+)\}\}", lambda m: data_uri(m.group(1)), src)
(HERE / "index.html").write_text(out, encoding="utf-8")
print(f"index.html: {len(out.encode()) / 1024:.0f} KB")
