"""allsportcatering.co.uk: Scrum V Café & Bistro, run by All Sport Catering (allsportcatering_website)
onto the Vesopa Cloud box. Run by .github/workflows/allsportcatering-site.yml over
SSH (askpass, set up there), after build.py has made index.html.

    python3 allsportcatering_website/deploy.py check   # what is there now; changes nothing
    python3 allsportcatering_website/deploy.py live    # web domain if missing, back up, upload, HTTPS, check

Made as a panel user does it, never by changing the panel or the mail set-up
(standing rule: "Do not alter coding in cloud Vesopa or mailbox, only create
everything being a user"). The domain's DNS and its mail (hello@, already
working) are on the box under a Hestia user. Everything goes under the
panel account of info@vesopasoftware.com (owner, 2026-12-07: "make the site
live ... within the account of info@vesopasoftware.com"): the panel user
whose contact email that is. If the domain's DNS or mail sits under another
panel user, it stops and says so: moving them would mean deleting and
re-creating them, which is never done here. The web domain goes under that
same user with the panel's own v-add-web-domain (www. as its alias), any
missing @ / www A record with v-add-dns-record, and a Let's Encrypt
certificate with v-add-letsencrypt-domain. Mail and existing DNS records are
not touched. Nothing on the server is deleted: the site's folder is backed up
first and only index.html is written. The Node app (app/server.js, the
site's orders, bookings, messages and admin) goes in private/nodeapp, its
data in private/scrumv-data (kept across deploys, backed up first), runs
under pm2 as the panel user by name, on 127.0.0.1:5097, behind the panel's
NodeJS proxy template with a nodeapp.conf include as the club sites do. The
first admin password is made once, emailed to info@vesopasoftware.com and
never printed.

The repository and its logs are public: this prints domains, counts and
status codes only.
"""
import io
import json
import socket
import sys
import tarfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "vesopa_go" / "tool"))
import go_site  # noqa: E402  (sh, status, the box's address, Hestia PATH)

DOMAIN = "allsportcatering.co.uk"
ACCOUNT = "info@vesopasoftware.com"
HOSTS = [DOMAIN, "www." + DOMAIN]
IP = go_site.HOST.split("@", 1)[1]
H = go_site.H
sh, status = go_site.sh, go_site.status
FILES = {"index.html": HERE / "index.html"}
# The Node app (app/server.js: the site's orders, bookings, messages and its
# small admin at /admin). Node's own modules only, so no npm install.
PORT = 5097  # 5090 Pontardawe, 5091 Loughor, 5095 admin console, 5085 Metric
APP_FILES = {"server.js": HERE / "app" / "server.js",
             "admin/index.html": HERE / "app" / "admin" / "index.html",
             "public/index.html": HERE / "index.html"}
MODEL = "/home/vesopasoftware/conf/web/auth.vesopa.com/nodeapp.conf"  # as PontardaweRFC/website/scripts/remote-install.sh


def find(pattern):
    found = sh(f"ls -d {pattern} 2>/dev/null || true").split()
    return sorted({p.split("/")[2] for p in found})


def account_user():
    """The panel user whose contact email is ACCOUNT, or None."""
    raw = sh(H + "v-list-users json", check=False)
    try:
        users = json.loads(raw)
    except ValueError:
        return None, 0
    found = [u for u, v in users.items() if str(v.get("CONTACT", "")).strip().lower() == ACCOUNT]
    return (found[0] if len(found) == 1 else None), len(found)


def pm2(user, args):
    """pm2 as the panel user, by name only (never 'restart all')."""
    return f"su - {user} -c 'PM2_HOME=/home/{user}/.pm2 pm2 {args}'"


def app_report(user):
    print("== app")
    print("  pm2 " + DOMAIN + ": " + ("running" if sh(pm2(user, f"describe {DOMAIN}") + " >/dev/null 2>&1 && echo yes || true", check=False) == "yes" else "not yet"))
    print(f"  port {PORT}: " + ("in use" if sh(f"ss -ltn | grep -q ':{PORT} ' && echo yes || true", check=False) == "yes" else "free"))
    print("  proxy template: " + (sh(H + f"v-list-web-domain {user} {DOMAIN} shell 2>/dev/null | awk '/^PROXY:/{{print $2}}'", check=False) or "none"))
    print(f"  health: {sh(f'curl -s -o /dev/null -w %{{http_code}} http://127.0.0.1:{PORT}/health || true', check=False) or 'no answer'}")


def deploy_app(user):
    """Upload the Node app, start it with pm2 and point the domain at it."""
    base = f"/home/{user}/web/{DOMAIN}/private"
    app, data = f"{base}/nodeapp", f"{base}/scrumv-data"
    print("== app")
    running = sh(pm2(user, f"describe {DOMAIN}") + " >/dev/null 2>&1 && echo yes || true", check=False) == "yes"
    if not running and sh(f"ss -ltn | grep -q ':{PORT} ' && echo yes || true", check=False) == "yes":
        raise SystemExit(f"! port {PORT} is taken by something else; pick another PORT in deploy.py")
    if sh(f"su - {user} -c 'command -v node' >/dev/null 2>&1 && echo yes || true", check=False) != "yes":
        raise SystemExit(f"! node is not on {user}'s PATH")
    stamp = time.strftime("%Y%m%d-%H%M%S")
    sh(f"if [ -d {app} ] || [ -d {data} ]; then tar -czf /home/{user}/backups/scrumv-app-{stamp}.tgz -C {base} "
       f"$(cd {base} && ls -d nodeapp scrumv-data 2>/dev/null) && chown {user}:{user} /home/{user}/backups/scrumv-app-{stamp}.tgz; fi")
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for rel, p in APP_FILES.items():
            tar.add(p, arcname=rel)
    sh(f"mkdir -p {app} {data} && cd {app} && tar -xzf - --no-same-owner && chown -R {user}:{user} {app} {data} "
       f"&& chmod 700 {data} && find {app} -type f -exec chmod 644 {{}} +", data=buf.getvalue())
    print(f"  {len(APP_FILES)} files up; data kept in {data} (mode 700)")

    env = f"PORT={PORT} DATA_DIR={data} SITE_URL=https://{DOMAIN}"
    # The first admin password: only if none is set yet. server.js emails it to
    # info@vesopasoftware.com and prints only whether it was handed to the mail server.
    out = sh(f"su - {user} -c 'cd {app} && {env} node server.js --init-admin'", check=False)
    print("  " + (out.splitlines()[-1] if out else "admin password: no answer from --init-admin"))

    if running:
        sh(f"su - {user} -c 'cd {app} && {env} PM2_HOME=/home/{user}/.pm2 pm2 restart {DOMAIN} --update-env' >/dev/null")
        print(f"  pm2 {DOMAIN}: restarted")
    else:
        sh(f"su - {user} -c 'cd {app} && {env} PM2_HOME=/home/{user}/.pm2 pm2 start {app}/server.js --name {DOMAIN} --cwd {app} --max-memory-restart 150M' >/dev/null")
        print(f"  pm2 {DOMAIN}: started")
    sh(pm2(user, "save") + " >/dev/null")

    if sh(H + f"v-list-web-domain {user} {DOMAIN} shell 2>/dev/null | awk '/^PROXY:/{{print $2}}'", check=False) != "NodeJS":
        sh(H + f"v-change-web-domain-proxy-tpl {user} {DOMAIN} NodeJS")
        print("  proxy template: NodeJS")
    conf = f"/home/{user}/conf/web/{DOMAIN}/nodeapp.conf"
    if sh(f"grep -qs '127.0.0.1:{PORT}' {conf} && echo yes || true", check=False) != "yes":
        if sh(f"[ -f {MODEL} ] && echo yes || true", check=False) != "yes":
            raise SystemExit(f"! no nginx include to copy; point {DOMAIN} at 127.0.0.1:{PORT} by hand")
        sh(f"mkdir -p /home/{user}/conf/web/{DOMAIN} && sed -E 's/127\\.0\\.0\\.1:[0-9]+/127.0.0.1:{PORT}/g; "
           f"s/localhost:[0-9]+/127.0.0.1:{PORT}/g; s/auth\\.vesopa\\.com/{DOMAIN}/g' {MODEL} > {conf}")
        print(f"  nginx: {DOMAIN} -> 127.0.0.1:{PORT}")
    sh(H + "v-restart-proxy >/dev/null 2>&1 || systemctl reload nginx || true; " + H + "v-restart-web >/dev/null 2>&1 || true", check=False)
    for _ in range(10):
        code = sh(f"curl -s -o /dev/null -w %{{http_code}} http://127.0.0.1:{PORT}/health || true", check=False)
        if code == "200":
            break
        time.sleep(2)
    if code != "200":
        raise SystemExit(f"! the app is not answering on {PORT} (pm2 logs {DOMAIN} as {user})")
    print("  health: 200")


def resolves(host):
    try:
        return sorted({a[4][0] for a in socket.getaddrinfo(host, 443, proto=socket.IPPROTO_TCP)})
    except OSError:
        return []


def dns_report(user):
    """The zone's records for @, www and *, and whether the box's DNS server
    loads the zone and answers for it. Public DNS data only."""
    print("== DNS records (@, www, *)")
    out = sh(H + f"v-list-dns-records {user} {DOMAIN} plain | awk '$2==\"@\"||$2==\"www\"||$2==\"*\" {{print \"  #\"$1\" \"$2\" \"$3\" \"$5}}'", check=False)
    print(out or "  none")
    chk = sh(f"command -v named-checkzone >/dev/null && named-checkzone {DOMAIN} /home/{user}/conf/dns/{DOMAIN}.db 2>&1 | tail -2 || echo 'named-checkzone not installed'", check=False)
    print("  zone check: " + " | ".join(chk.splitlines()))
    for q in (DOMAIN + " A", "www." + DOMAIN + " A", DOMAIN + " MX"):
        ans = sh(f"command -v dig >/dev/null && dig +short @127.0.0.1 {q} | tr '\\n' ' ' || echo 'dig not installed'", check=False)
        print(f"  box answers {q}: {ans.strip() or 'nothing'}")


def main(mode):
    for rel, p in FILES.items():
        if not p.exists():
            raise SystemExit(f"! {rel} missing: run build.py first")
    html = FILES["index.html"].read_text(encoding="utf-8")
    if "{{IMG:" in html:
        raise SystemExit("! index.html still has image tokens: run build.py")
    print(f"== {DOMAIN}: index.html {len(html.encode()) // 1024} KB")

    web = find(f"/home/*/web/{DOMAIN}/public_html")
    dns = find(f"/home/*/conf/dns/{DOMAIN}.db")
    mail = find(f"/home/*/conf/mail/{DOMAIN}")
    print(f"  web domain on the box: {'yes' if web else 'not yet'}")
    print(f"  DNS zone on the box: {'yes' if dns else 'no'}")
    print(f"  mail domain on the box: {'yes' if mail else 'no'}")
    owners = set(web) | set(dns) | set(mail)
    account, n = account_user()
    print(f"  panel account {ACCOUNT}: {'found' if account else ('none' if n == 0 else f'{n} users share it')}")
    if owners:
        print(f"  {DOMAIN} is under that account: {'yes' if owners == {account} else 'no'}")
    if len(owners) > 1:
        raise SystemExit(f"! {DOMAIN} is split across {len(owners)} panel users; sort that out in the panel first")
    for h in HOSTS:
        print(f"  {h} resolves to: {', '.join(resolves(h)) or 'nothing'} (the box is {IP})")
        print(f"  https://{h}/: {status(f'https://{h}/')}")
    if dns:
        dns_report(dns[0])
    if web:
        app_report(web[0])
    if mode != "live":
        return
    if not account:
        raise SystemExit(f"! no single panel user has the contact email {ACCOUNT}; make that account in the panel first")
    if owners and owners != {account}:
        raise SystemExit(f"! {DOMAIN}'s DNS or mail is under another panel user, not {ACCOUNT}'s. Moving it means deleting and "
                         "re-creating it (and the hello@ mailbox), which this never does: move it in the panel, then run again")
    user = account
    folder = f"/home/{user}/web/{DOMAIN}/public_html"

    print("== domain")
    if web:
        print("  web domain: there")
    else:
        sh(H + f"v-add-web-domain {user} {DOMAIN} {IP} yes www.{DOMAIN}")
        print("  web domain: added (with www.)")
    if not dns and not mail and not web:
        # Nothing on the box yet: the domain's DNS zone, as the panel adds it
        # (its own @, www and mail records pointing at the box).
        sh(H + f"v-add-dns-domain {user} {DOMAIN} {IP}")
        dns = [user]
        print("  DNS zone: added")
    if dns:
        # Any record on the name (A, CNAME, ...) counts: an A beside a CNAME
        # would make the zone invalid.
        recs = sh(H + f"v-list-dns-records {user} {DOMAIN} plain | awk '{{print $2}}'", check=False).split()
        for name in ("@", "www"):
            if name in recs:
                print(f"  DNS: {name} there")
            else:
                sh(H + f"v-add-dns-record {user} {DOMAIN} {name} A {IP}")
                print(f"  DNS: {name} A {IP} added")
    elif IP not in resolves(DOMAIN):
        print(f"  DNS is not on the box: A records for @ and www -> {IP} are needed where {DOMAIN}'s DNS is kept")

    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup = f"/home/{user}/backups/allsport-site-{stamp}.tgz"
    sh(f"mkdir -p /home/{user}/backups && chmod 700 /home/{user}/backups && tar -czf {backup} -C {folder} . && chown {user}:{user} {backup}")
    print(f"== backup\n  {backup}")

    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for rel, p in FILES.items():
            tar.add(p, arcname=rel)
    sh(f"cd {folder} && tar -xzf - --no-same-owner && chown {user}:{user} {' '.join(FILES)} && chmod 644 {' '.join(FILES)}", data=buf.getvalue())
    print(f"== upload\n  {len(FILES)} file up (public_html; the Node app serves the site)")

    deploy_app(user)

    print("== HTTPS")
    ssl = lambda: '"yes"' in sh(H + f"v-list-web-domain {user} {DOMAIN} json | grep '\"SSL\"' || true", check=False)  # noqa: E731
    if ssl():
        print("  certificate: there")
    else:
        for _ in range(8):
            res = sh(H + f"v-add-letsencrypt-domain {user} {DOMAIN} www.{DOMAIN} no 2>&1 | tail -1", check=False)
            if ssl():
                print("  certificate: issued")
                break
            print(f"  certificate: not yet ({res[-90:]}); waiting for DNS")
            time.sleep(30)
        else:
            raise SystemExit(f"! no certificate: {DOMAIN} and www. must resolve to {IP} first. The site is uploaded; run again once they do.")

    time.sleep(3)
    print("== check")
    bad = 0
    for h in HOSTS:
        code = status(f"https://{h}/")
        bad += code != 200
        print(f"  https://{h}/: {code}")
    if bad:
        raise SystemExit(f"! {bad} addresses did not answer 200")
    if "Scrum V" not in go_site.page(f"https://{DOMAIN}/"):
        raise SystemExit("! the live page is not the café site")
    print("  live page is the café site")
    for path, want in (("/api/site", 200), ("/admin", 200), ("/health", 200)):
        code = status(f"https://{DOMAIN}{path}")
        print(f"  https://{DOMAIN}{path}: {code}")
        bad += code != want
    if bad:
        raise SystemExit("! the app's pages did not all answer 200")


if __name__ == "__main__":
    m = sys.argv[1] if len(sys.argv) > 1 else ""
    if m not in ("check", "live"):
        raise SystemExit(__doc__)
    main(m)
