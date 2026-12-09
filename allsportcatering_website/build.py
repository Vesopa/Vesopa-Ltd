"""Build the single-file All Sport Catering site: inlines photos/*.webp into
index.src.html as data URIs and writes index.html.

    python3 allsportcatering_website/build.py

The pictures in photos/ are original 3D illustrations made for this site by
render/render.js (three.js scenes in render/scenes.html). No Vesopa or stock
pictures are used.
"""
import base64
import json
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent


def data_uri(name):
    raw = (HERE / "photos" / f"{name}.webp").read_bytes()
    return "data:image/webp;base64," + base64.b64encode(raw).decode()


src = (HERE / "index.src.html").read_text(encoding="utf-8")
# The menu lives in app/menu.json, shared with the server.
src = src.replace("{{MENU}}", json.dumps(json.loads((HERE / "app" / "menu.json").read_text(encoding="utf-8")), ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/"))
out = re.sub(r"\{\{IMG:([a-z0-9-]+)\}\}", lambda m: data_uri(m.group(1)), src)
(HERE / "index.html").write_text(out, encoding="utf-8")
print(f"index.html: {len(out.encode()) / 1024:.0f} KB")
