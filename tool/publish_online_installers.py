"""Put the online installers on admin.vesopa.com (2026-12-11).

    python -I tool/publish_online_installers.py dist/online/VesopaEPOS-Online.exe [...]

Copies each to the admin app's RELEASES_DIR/online (default: the folder
beside the app, as src/config.js), where GET /get/<name> serves it to anyone:
https://admin.vesopa.com/get/VesopaEPOS-Online.exe

Only files named <App>-Online.exe. Nothing else on the box changes.
"""
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
USER = "vesopasoftware"
APP = f"/home/{USER}/web/admin.vesopa.com/private/nodeapp"
NAME = re.compile(r"^Vesopa[A-Za-z]+-Online\.exe$")

sys.path.insert(0, str(ROOT / "tool"))
import deploy_memberships  # noqa: E402,F401  (loads .env.claude into the environment)


def ssh(*args):
    r = subprocess.run([sys.executable, str(ROOT / "tool" / "cloud_ssh.py"), *args],
                       cwd=str(ROOT), text=True, encoding="utf-8", errors="replace", capture_output=True)
    if (r.stdout or "").strip():
        print(r.stdout.rstrip())
    if r.returncode != 0:
        print((r.stderr or "").rstrip(), file=sys.stderr)
        raise SystemExit(f"failed: {args[0]}")
    return r.stdout


def main():
    files = [pathlib.Path(a).resolve() for a in sys.argv[1:]]
    if not files:
        raise SystemExit(__doc__)
    for f in files:
        if not f.is_file() or not NAME.match(f.name):
            raise SystemExit(f"{f} is not an online installer")
    stage = pathlib.Path(tempfile.mkdtemp(prefix="online-"))
    remote = f"/tmp/.online-{time.strftime('%Y%m%d%H%M%S')}"
    try:
        for f in files:
            shutil.copy(f, stage / f.name)
        ssh("put", str(stage), remote)
    finally:
        shutil.rmtree(stage, ignore_errors=True)
    # RELEASES_DIR from the app's .env, else src/config.js's default.
    ssh("run",
        f"cd {APP} && D=$(grep -E '^RELEASES_DIR=' .env | cut -d= -f2-); D=${{D:-$(cd .. && pwd)/releases}}; "
        f"mkdir -p \"$D/online\" && cp {remote}/*.exe \"$D/online/\" && chown -R {USER}:{USER} \"$D/online\" && "
        f"rm -rf {remote} && ls -la \"$D/online\"")
    for f in files:
        print(f"✓ https://admin.vesopa.com/get/{f.name}")


if __name__ == "__main__":
    main()
