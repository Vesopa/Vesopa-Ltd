"""Make a white-background photo for each dish on the Scrum Five menu with
Google Gemini image generation, and point app/menu.json at it.

    python3 allsportcatering_website/make_photos.py            # dishes without a photo
    python3 allsportcatering_website/make_photos.py front-row  # just these (by id)
    python3 allsportcatering_website/make_photos.py --all      # every dish again

The API key is never read here: in the cloud session the network proxy adds
it to requests for generativelanguage.googleapis.com (saved as a network
secret). Elsewhere, set GEMINI_API_KEY.

Pictures are written to app/public-img/<id>.webp (800 x 600) and published at
/img/<id>.webp by the Node app. They are AI pictures for illustration; the
café's own photos can replace any of them with the same file name.
"""
import base64
import io
import json
import os
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
MENU = HERE / "app" / "menu.json"
OUT = HERE / "app" / "public-img"
MODEL = os.environ.get("GEMINI_IMAGE_MODEL", "gemini-2.5-flash-image")
URL = f"https://generativelanguage.googleapis.com/v1beta/models/{MODEL}:generateContent"

STYLE = (
    "Professional, realistic food photograph for a British rugby-club café menu. Generous, hearty portion. "
    "One portion, plated as a real café would serve it, on a plain white plate or in a simple white bowl or basket where fitting. "
    "Isolated on a pure white seamless background (#FFFFFF), soft natural studio light, gentle shadow under the plate, "
    "camera at a 40-degree angle, sharp focus, appetising, true-to-life colours and portion size. "
    "The whole background must be pure white with nothing else in frame: no table, no wood, no cloth. "
    "No text, no writing, no logos, no hands, no people, no cutlery clutter, no extra props, no other dishes."
)


def prompt_for(section, item):
    what = item["name"]
    if section in ("Loaded Fries", "Wraps", "Jacket Potatoes"):
        what = f"{section[:-1] if section.endswith('s') else section} with {item['name']}"
        if section == "Loaded Fries":
            what = f"a portion of loaded fries topped with {item['name']}"
        if section == "Jacket Potatoes":
            what = f"a jacket potato filled with {item['name']}"
        if section == "Wraps":
            what = f"a toasted tortilla wrap filled with {item['name']}, cut in half to show the filling"
    extra = {
        "Basket Meals": " Served in a small basket lined with paper, with rustic skin-on fries.",
        "Burgers": " Served in a glossy brioche bun with a side of chips.",
        "Kids Menu": " A child-sized portion.",
        "Pancakes": " Three fluffy American-style buttermilk pancakes, stacked.",
    }.get(section, "")
    desc = f" It contains: {item['desc']}." if item.get("desc") else ""
    return f"{STYLE}\nThe dish: {what}.{desc}{extra}"


def generate(prompt):
    body = json.dumps({
        "contents": [{"parts": [{"text": prompt}]}],
        "generationConfig": {"responseModalities": ["IMAGE"], "imageConfig": {"aspectRatio": "4:3"}},
    }).encode()
    headers = {"Content-Type": "application/json"}
    if os.environ.get("GEMINI_API_KEY"):
        headers["x-goog-api-key"] = os.environ["GEMINI_API_KEY"]
    else:
        headers["x-goog-api-key"] = "set-by-proxy"  # replaced by the session's network secret
    for attempt in range(4):
        try:
            req = urllib.request.Request(URL, data=body, headers=headers)
            with urllib.request.urlopen(req, timeout=180) as r:
                data = json.load(r)
            for part in data["candidates"][0]["content"]["parts"]:
                if "inlineData" in part:
                    return base64.b64decode(part["inlineData"]["data"])
            raise RuntimeError("no image in the reply")
        except urllib.error.HTTPError as e:
            msg = e.read().decode("utf-8", "replace")[:300]
            if e.code in (429, 500, 503) and attempt < 3:
                time.sleep(20 * (attempt + 1))
                continue
            raise SystemExit(f"Gemini said {e.code}: {msg}")
    raise SystemExit("Gemini kept failing")


def to_webp(raw, path):
    im = Image.open(io.BytesIO(raw)).convert("RGB")
    w, h = im.size  # crop to 4:3, then 800 x 600
    tw, th = (w, round(w * 3 / 4)) if w * 3 / 4 <= h else (round(h * 4 / 3), h)
    im = im.crop(((w - tw) // 2, (h - th) // 2, (w + tw) // 2, (h + th) // 2)).resize((800, 600), Image.LANCZOS)
    im.save(path, "WEBP", quality=78, method=6)


def main(args):
    menu = json.loads(MENU.read_text(encoding="utf-8"))
    OUT.mkdir(exist_ok=True)
    every = "--all" in args
    only = {a for a in args if not a.startswith("--")}
    made = 0
    for sec in menu:
        for it in sec["items"]:
            if it["id"].endswith("-deal"):
                continue
            path = OUT / f"{it['id']}.webp"
            if only and it["id"] not in only:
                continue
            if path.exists() and not every and not only:
                it["img"] = f"img/{it['id']}.webp"
                continue
            print(f"  {sec['cat']}: {it['name']} ...", flush=True)
            to_webp(generate(prompt_for(sec["cat"], it)), path)
            it["img"] = f"img/{it['id']}.webp"
            it["credit"] = "AI-generated illustration"
            it.pop("creditUrl", None)
            made += 1
            MENU.write_text(json.dumps(menu, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    MENU.write_text(json.dumps(menu, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"{made} photos made; {sum(1 for s in menu for i in s['items'] if i.get('img'))} dishes have a photo")


if __name__ == "__main__":
    main(sys.argv[1:])
