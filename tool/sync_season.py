"""Put shared/season (the seasonal look) into both websites.

    python3 tool/sync_season.py            copy
    python3 tool/sync_season.py --check    exit 1 if a copy is out of step
"""
import filecmp
import pathlib
import shutil
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "shared" / "season"
SITES = [ROOT / "vesopa_web/public/library/season", ROOT / "vesopasoftware/site/season"]
FILES = ["season.js", "season.css", "opening.js", *(f"img/{p.name}" for p in sorted((SRC / "img").iterdir()))]


def main():
    check = "--check" in sys.argv
    stale = []
    for site in SITES:
        for f in FILES:
            to = site / f
            if to.exists() and filecmp.cmp(SRC / f, to, shallow=False):
                continue
            stale.append(str(to.relative_to(ROOT)))
            if not check:
                to.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(SRC / f, to)
    print(("out of step: " if check else "copied: ") + (", ".join(stale) or "nothing"))
    return 1 if check and stale else 0


if __name__ == "__main__":
    sys.exit(main())
