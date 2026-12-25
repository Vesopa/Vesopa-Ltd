"""vesopa.com's home page (vesopa_com/site) on the Cloud box.

    python tool/deploy_vesopa_com.py check   what is there now
    python tool/deploy_vesopa_com.py live    upload, switch on, check; back off by itself if a check fails
    python tool/deploy_vesopa_com.py off     the home page redirects again as before

Only the home page and its own files are answered; every other address keeps the
panel's redirect. Read vesopa_com/README.md first.
"""
import hashlib
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[1]
SITE = ROOT / "vesopa_com" / "site"
SSH = os.environ.get("VESOPA_SSH", str(ROOT / ".claude/skills/vesopa-ops/scripts/vesopa_ssh.py"))
SHOW = "/home/vesopasoftware/web/vesopa.com/private/show"
CONF = "/home/vesopasoftware/conf/web/vesopa.com/nginx.ssl.conf_0vesopa_show"
NGINX = r"""# The Christmas film on vesopa.com's home page (tool/deploy_vesopa_com.py).
# Answered before this domain's redirect; delete this file and reload to undo.
rewrite ^/$ /_show/index.html last;
rewrite ^/((?:show\.(?:css|js)|opening\.js|archivo-latin\.woff2|favicon\.(?:svg|ico)|apple-touch-icon\.png|icon-(?:192|512)\.png|site\.webmanifest|robots\.txt|sitemap\.xml|img/[a-z]+\.(?:webp|png)|film/[a-z0-9-]+\.(?:mp4|m4a|jpg)))$ /_show/$1 last;
location ^~ /_show/ {
    alias SHOW/;
    types { text/html html; text/css css; text/javascript js; font/woff2 woff2; image/svg+xml svg; image/webp webp; image/png png; image/jpeg jpg; video/mp4 mp4; audio/mp4 m4a; image/x-icon ico; application/manifest+json webmanifest; text/plain txt; application/xml xml; }
    charset utf-8;
    add_header Cache-Control "public, max-age=300";
    add_header Strict-Transport-Security "max-age=31536000;" always;
    add_header X-Content-Type-Options nosniff;
    add_header Referrer-Policy strict-origin-when-cross-origin;
}
""".replace("SHOW", SHOW)


def ssh(cmd):
    p = subprocess.run([sys.executable, SSH, "run", cmd], capture_output=True, text=True, encoding="utf-8", errors="replace")
    return p.returncode, (p.stdout + p.stderr).strip()


class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a):
        return None


def get(url):
    try:
        r = urllib.request.build_opener(Stay).open(urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (vesopa.com check)"}), timeout=20)
        return r.status, r.headers, r.read(4000).decode("utf-8", "replace")
    except urllib.error.HTTPError as e:
        return e.code, e.headers, ""


def look(live):
    """True when every address answers as it should."""
    bad = []

    def say(ok, words):
        print(("  ok  " if ok else "  NO  ") + words)
        if not ok:
            bad.append(words)

    s, h, b = get("https://vesopa.com/?2026")
    say((s == 200 and "Merry Christmas" in b) == live, f"home page: {s} {h.get('Location') or ''}")
    s, h, _ = get("https://vesopa.com/about")
    say(s == 301 and h.get("Location") == "https://vesopa.co.uk/about", f"another address still redirects: {s} {h.get('Location')}")
    s, h, _ = get("https://vesopa.co.uk/")
    say(s == 302 and h.get("Location") == "https://vesopasoftware.com/", f"vesopa.co.uk: {s} {h.get('Location')}")
    for f in ("apple-app-site-association", "assetlinks.json"):
        s, h, b = get("https://vesopa.com/.well-known/" + f)
        say(s == 200 and "pontardawerfc" in b, f"the apps' passkey file {f}: {s}")
    if live:
        for p in sorted(SITE.rglob("*")):
            if p.is_file() and p.name != "index.html":
                u = p.relative_to(SITE).as_posix()
                r = urllib.request.urlopen(urllib.request.Request("https://vesopa.com/" + u, method="HEAD", headers={"User-Agent": "Mozilla/5.0"}), timeout=20)
                if int(r.headers.get("Content-Length") or 0) != p.stat().st_size:
                    say(False, f"{u}: {r.status} {r.headers.get('Content-Length')} bytes, should be {p.stat().st_size}")
        say(True, "every file of the page is there in full" if not bad else "files looked at")
    return not bad


def off():
    print(ssh(f"rm -f {CONF} && nginx -t 2>&1 | tail -1 && systemctl reload nginx && echo reloaded")[1])


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "check"
    if mode == "off":
        off()
        return 0 if look(False) else 1
    if mode == "check":
        print(ssh(f"ls -la {SHOW} {CONF} 2>&1 | head -20")[1])
        look(get("https://vesopa.com/?2026")[0] == 200)
        return 0
    if mode != "live":
        sys.exit(__doc__)
    shutil.copy2(ROOT / "shared/season/opening.js", SITE / "opening.js")
    # Only what is new or different goes up; the rest is copied on the server.
    there = dict(reversed(l.split(None, 1)) for l in ssh(f"cd {SHOW} 2>/dev/null && find . -type f -exec sha256sum {{}} +")[1].splitlines() if len(l.split(None, 1)) == 2 and len(l.split()[0]) == 64)
    with tempfile.TemporaryDirectory() as t:
        up = pathlib.Path(t) / "up"
        up.mkdir()
        for f in (x for x in SITE.rglob("*") if x.is_file()):
            r = f.relative_to(SITE)
            if there.get("./" + r.as_posix()) != hashlib.sha256(f.read_bytes()).hexdigest():
                (up / r).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(f, up / r)
        n = sum(1 for x in up.rglob("*") if x.is_file())
        print(f"{n} files to send")
        print(ssh(f"rm -rf {SHOW}.new; [ -d {SHOW} ] && cp -a {SHOW} {SHOW}.new || mkdir -p {SHOW}.new")[1])
        if n and subprocess.run([sys.executable, SSH, "put", str(up), SHOW + ".new"], text=True).returncode:
            sys.exit("upload failed: nothing changed")
    conf = NGINX.replace("'", "'\\''")
    code, out = ssh(
        f"set -e; chown -R vesopasoftware:www-data {SHOW}.new; find {SHOW}.new -type d -exec chmod 755 {{}} +; find {SHOW}.new -type f -exec chmod 644 {{}} +; "
        f"chmod o+x $(dirname {SHOW}); rm -rf {SHOW}.old; [ -d {SHOW} ] && mv {SHOW} {SHOW}.old; mv {SHOW}.new {SHOW}; "
        f"printf '%s' '{conf}' > {CONF}; nginx -t 2>&1 | tail -1; nginx -t 2>/dev/null && systemctl reload nginx && echo reloaded")
    print(out)
    if code or "reloaded" not in out:
        print("nginx did not take it: off again")
        off()
        return 1
    if not look(True):
        print("a check failed: off again")
        off()
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
