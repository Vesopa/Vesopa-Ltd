"""Translate the Welsh catalogue with Google Gemini (owner, 2026-12-21: "use
Gemini for the translation").

    python3 tool/welsh_gemini.py [--only-missing]

The key comes from GEMINI_API_KEY in the environment, or else from
.env.claude-tools or .env.claude at the repository root (both gitignored), as
tool/gemini_image.py does: run it on the owner's computer, or from
.github/workflows/welsh-gemini.yml with the GEMINI_API_KEY secret. Reads every visible string (tool/welsh_strings.py),
sends them to Gemini in batches with shared/welsh/glossary.md, checks each
answer (every {0} kept, same line breaks, not empty) and writes
shared/welsh/cy.gemini.json: English -> Welsh, plus "_failed": strings Gemini
could not give a usable answer for. A person then checks it against the
catalogue and copies it into shared/welsh/cy.json.
"""

import concurrent.futures as cf
import json
import os
import pathlib
import re
import sys
import time
import urllib.error
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import welsh_strings as ws  # noqa: E402

URL = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
MODELS = [m for m in os.environ.get("GEMINI_MODELS", "gemini-3.5-flash,gemini-3.5-flash-lite,gemini-2.5-flash").split(",") if m]
OUT = ws.ROOT / "shared" / "welsh" / "cy.gemini.json"
GLOSSARY = (ws.ROOT / "shared" / "welsh" / "glossary.md").read_text(encoding="utf-8")
BATCH = 120

SYSTEM = """You are a professional Welsh (Cymraeg) software localiser. You translate the
user interface of Vesopa, UK hospitality till (point-of-sale) software: Vesopa EPOS
(the till), Vesopa Go (phone and tablet app) and the Vesopa back office (web).

Rules:
- Natural, correct Welsh with correct mutations; formal "chi".
- Buttons and labels: verb-noun ("Cadw", "Canslo"). Instructions: -wch imperative ("Pwyswch").
- Placeholders {0}, {1} ... are values. Keep every one exactly once; you may reorder them.
- Keep the same number of line breaks and the same layout (lists, bullets), and keep
  leading/trailing punctuation such as ":" "…" "·" "—".
- Keep brand and product names, URLs, emails, £ amounts, numbers and code-like text unchanged.
- A fragment of a sentence stays a fragment. Text that is not for people (code, CSS
  class, data key) is returned unchanged.
- Follow this glossary every time:

""" + GLOSSARY + """

Answer with one JSON object: {"t": ["Welsh for item 0", "Welsh for item 1", ...]} in the
same order and count as the input list. Nothing else."""


def ph(s):
    return sorted(re.findall(r"\{\d+\}", s))


_TAGS = re.compile(r"</?[a-zA-Z][^<>]*>")


def _shape(t):
    """What must not change: which lines are blank, and the spaces at each
    line's ends."""
    return [(ln.strip() == "", ln[:len(ln) - len(ln.lstrip())], ln[len(ln.rstrip()):])
            for ln in t.split("\n")]


def usable(en, cy):
    """Every {n} kept, the same line breaks (and blank lines), the same spaces
    round the ends, and any HTML tags exactly as they were."""
    return (isinstance(cy, str) and cy.strip() != "" and ph(en) == ph(cy)
            and en.count("\n") == cy.count("\n") and _shape(en) == _shape(cy)
            and _TAGS.findall(en) == _TAGS.findall(cy))


def call(model, items, key):
    body = {
        "systemInstruction": {"parts": [{"text": SYSTEM}]},
        "contents": [{"role": "user", "parts": [{"text": json.dumps({"items": items}, ensure_ascii=False)}]}],
        "generationConfig": {"temperature": 0.2, "responseMimeType": "application/json"},
    }
    req = urllib.request.Request(URL.format(model=model), data=json.dumps(body).encode(), headers={
        "x-goog-api-key": key, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=300) as r:
        data = json.loads(r.read())
    text = "".join(p.get("text", "") for p in data["candidates"][0]["content"]["parts"])
    text = re.sub(r"^```(json)?|```$", "", text.strip()).strip()
    out = json.loads(text)["t"]
    if len(out) != len(items):
        raise ValueError("answer has %d items, asked %d" % (len(out), len(items)))
    return out


def find_key():
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    if key:
        return key
    for name in (".env.claude-tools", ".env.claude"):
        f = ws.ROOT / name
        if f.exists():
            for line in f.read_text(encoding="utf-8", errors="replace").splitlines():
                m = re.match(r"^GEMINI_API_KEY=(.*)$", line.strip())
                if m and m.group(1).strip():
                    return m.group(1).strip().strip('"').strip("'")
    return ""


def translate(batch, key, model_box):
    last = None
    for attempt in range(4):
        model = model_box[0]
        try:
            got = call(model, batch, key)
            return {en: cy for en, cy in zip(batch, got)}
        except urllib.error.HTTPError as e:
            last = "HTTP %s %s" % (e.code, e.read()[:200])
            if e.code in (400, 404) and ("model" in last.lower() or e.code == 404) and len(model_box) > 1:
                model_box.pop(0)
                continue
            if e.code in (401, 403):
                raise SystemExit("Gemini refused the key (%s). Check the GEMINI_API_KEY secret." % e.code)
        except Exception as e:  # noqa: BLE001
            last = str(e)[:200]
        time.sleep(5 * (attempt + 1))
    print("batch failed:", last, flush=True)
    return {}


def main():
    key = find_key()
    if not key:
        raise SystemExit("No GEMINI_API_KEY in the environment, .env.claude-tools or .env.claude.")
    strings = set()
    for app in ws.APPS:
        strings.update(ws._key(s) for s in ws.strings_for(app))
    strings = sorted(strings)
    done = {}
    if "--only-missing" in sys.argv and OUT.exists():
        done = {k: v for k, v in json.loads(OUT.read_text(encoding="utf-8")).items() if not k.startswith("_")}
    todo = [s for s in strings if s not in done]
    print("%d strings, %d to translate, models %s" % (len(strings), len(todo), MODELS), flush=True)
    model_box = list(MODELS)
    batches = [todo[i:i + BATCH] for i in range(0, len(todo), BATCH)]
    with cf.ThreadPoolExecutor(max_workers=6) as pool:
        for n, res in enumerate(pool.map(lambda b: translate(b, key, model_box), batches), 1):
            done.update(res)
            if n % 10 == 0:
                print("%d/%d batches" % (n, len(batches)), flush=True)
    # one retry, one at a time, for anything unusable
    bad = [s for s in strings if not usable(s, done.get(s))]
    for i in range(0, len(bad), 20):
        res = translate(bad[i:i + 20], key, model_box)
        done.update({k: v for k, v in res.items() if usable(k, v)})
    failed = sorted(s for s in strings if not usable(s, done.get(s)))
    out = {s: done[s] for s in strings if usable(s, done.get(s))}
    out["_model"] = model_box[0]
    out["_failed"] = failed
    OUT.write_bytes((json.dumps(out, ensure_ascii=False, indent=1, sort_keys=True) + "\n").encode("utf-8"))
    print("wrote %d translations with %s, %d failed" % (len(out) - 2, model_box[0], len(failed)))


if __name__ == "__main__":
    main()
