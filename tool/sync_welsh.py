"""Copy the Welsh engine from shared/welsh to each website that uses it.

    python tool/sync_welsh.py          # copy
    python tool/sync_welsh.py --check  # say which copies differ, change nothing
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
SRC = ROOT / "shared" / "welsh"
# vesopasoftware is an ES-module package, so its copy is a .cjs file.
COPIES = {
    "welsh.js": ["vesopa_web/src/welsh/welsh.js", "vesopa_auth/src/welsh/welsh.js", "vesopasoftware/server/welsh/welsh.cjs",
                 "vesopa_server/src/welsh/welsh.js"],
    "welsh-client.js": ["vesopa_web/src/welsh/welsh-client.js", "vesopa_auth/src/welsh/welsh-client.js", "vesopasoftware/server/welsh/welsh-client.js",
                        "vesopa_server/src/welsh/welsh-client.js"],
}


def main():
    check = "--check" in sys.argv
    bad = 0
    for name, targets in COPIES.items():
        want = (SRC / name).read_bytes()
        for t in targets:
            p = ROOT / t
            if p.exists() and p.read_bytes() == want:
                continue
            bad += 1
            print(("differs " if check else "copied  ") + t)
            if not check:
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(want)
    if check and bad:
        sys.exit(1)


if __name__ == "__main__":
    main()
