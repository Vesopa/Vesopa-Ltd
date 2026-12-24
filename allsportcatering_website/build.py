"""Build the single-file All Sport Catering site: inlines photos/*.webp into
index.src.html as data URIs and writes index.html.

    python3 allsportcatering_website/build.py

The pictures in photos/ are original 3D illustrations made for this site by
render/render.js (three.js scenes in render/scenes.html). assets/ holds the
payment logos and the Vesopa logo (copied from vesopa_web/public/assets, the
owner's request 2026-12-10), inlined where the page says {{ASSET:<file>}}.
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
MIME = {".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp"}
src = re.sub(r"\{\{ASSET:([a-z0-9.-]+)\}\}", lambda m: f"data:{MIME[Path(m.group(1)).suffix]};base64," + base64.b64encode((HERE / "assets" / m.group(1)).read_bytes()).decode(), src)
out = re.sub(r"\{\{IMG:([a-z0-9-]+)\}\}", lambda m: data_uri(m.group(1)), src)
(HERE / "index.html").write_text(out, encoding="utf-8")
print(f"index.html: {len(out.encode()) / 1024:.0f} KB")

# preview.html: the same page with the dish photos (app/public-img) built in as data URIs.
# Publish THIS file as the Claude preview: the Claude app's viewer does not load the
# separate img/*.webp files, so photos only show there when they are inside the page.
# (preview.html is not deployed; the live site serves img/ from the server.)
def dish_uri(m):
    f = HERE / "app" / "public-img" / m.group(1)
    return "data:image/webp;base64," + base64.b64encode(f.read_bytes()).decode() if f.exists() else m.group(0)


preview = re.sub(r"img/([a-z0-9-]+\.webp)", dish_uri, out)
(HERE / "preview.html").write_text(preview, encoding="utf-8")
print(f"preview.html: {len(preview.encode()) / 1024:.0f} KB (publish this one as the preview)")
