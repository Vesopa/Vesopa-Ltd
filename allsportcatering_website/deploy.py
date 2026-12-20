"""scrumvcafe.site: Scrum V Café & Bistro, run by All Sport Catering
(allsportcatering_website), on the Vesopa Cloud box. Run by
.github/workflows/allsportcatering-site.yml over SSH (askpass, set up there),
after build.py has made index.html.

    python3 allsportcatering_website/deploy.py check   # what is there now; changes nothing
    python3 allsportcatering_website/deploy.py live    # set up / update, back up first, check
    python3 allsportcatering_website/deploy.py fix-dns # only: drop a www A record that sits beside a www CNAME
    python3 allsportcatering_website/deploy.py resend-passwords  # re-email both first passwords to RESEND_TO
    python3 allsportcatering_website/deploy.py test-mail # only: the app's test email to info@, and what the relay did
    python3 allsportcatering_website/deploy.py stats   # read-only: visits per day from the web server's logs (totals only)

Owner, 2026-12-08: the site moves to scrumvcafe.site; allsportcatering.co.uk
(and www.) forwards visitors there (301, done by the app itself) and keeps its
hello@ mailbox and DNS untouched. The site shows hello@scrumvcafe.site and new
orders, bookings and messages are emailed there. If that mailbox is not on
the box, live makes it as the panel user (owner, 2026-12-08: "You create it")
with a generated password that is emailed only to info@vesopasoftware.com
and never printed.

fix-dns (owner, 2026-12-08: "Yes, delete #24 now"): an earlier run added a
www A record to the allsportcatering.co.uk zone beside its www CNAME; the
zone then failed to load and the domain (site and hello@ mail) went dark.
This deletes a www A record only when a www CNAME is also there, by its
record id, and nothing else; live does the same first.

Made as a panel user does it, never by changing the panel or the mail set-up
(standing rule: "Do not alter coding in cloud Vesopa or mailbox, only create
everything being a user"). Everything is under the panel account of
info@vesopasoftware.com: the panel user whose contact email that is. If a
domain's web, DNS or mail sits under another panel user it stops and says so
(moving means deleting and re-creating, never done here).

  * web domain scrumvcafe.site (www. alias) with v-add-web-domain if missing,
    an @ / www A record only where the name has no record at all, a backup of
    public_html, index.html uploaded there, Let's Encrypt
  * the Node app (app/server.js: orders, bookings, messages, the admin at
    /admin) in scrumvcafe.site/private/nodeapp, data in private/scrumv-data
    (mode 700, kept across deploys, backed up first). The first deploy copies
    the data the app had under allsportcatering.co.uk (admin login, orders,
    menu) and leaves the old copy where it was
  * pm2 "scrumvcafe.site" as the panel user on 127.0.0.1:5097, by name only;
    the earlier pm2 "allsportcatering.co.uk" (same app, same port) is removed
    by name first
  * both domains use the panel's NodeJS proxy template with a nodeapp.conf
    include pointing at 5097, as the club sites do
  * the admin has no password: sign-in is by a 6-digit code emailed to
    hello@scrumvcafe.site (owner, 2026-12-08); old password files are removed

The repository and its logs are public: this prints domains, counts and
status codes only.
"""
import io
import json
import os
import re
import socket
import sys
import tarfile
import time
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "vesopa_go" / "tool"))
import go_site  # noqa: E402  (sh, status, the box's address, Hestia PATH)

DOMAIN = "scrumvcafe.site"
OLD = "allsportcatering.co.uk"  # forwards to DOMAIN; its mail stays
MAILBOX = "hello"               # hello@scrumvcafe.site
ACCOUNT = "info@vesopasoftware.com"
IP = go_site.HOST.split("@", 1)[1]
H = go_site.H
sh, status = go_site.sh, go_site.status
PORT = 5097  # 5090 Pontardawe, 5091 Loughor, 5095 admin console, 5085 Metric
FILES = {"index.html": HERE / "index.html"}
APP_FILES = {"server.js": HERE / "app" / "server.js",
             "menu.json": HERE / "app" / "menu.json",
             "admin/index.html": HERE / "app" / "admin" / "index.html",
             "public/index.html": HERE / "index.html",
             # The privacy policy the Scrum V Express app's store listings link to.
             "public/privacy.html": HERE / "app" / "privacy.html",
             # The cup logo as the site's icons and web manifest (owner, 2026-12-20),
             # served at the site's root: /favicon-32.png, /apple-touch-icon.png, ...
             **{f"public/{p.name}": p for p in sorted((HERE / "app" / "public-icons").iterdir())},
             # dish photos (make_photos.py), served at /img/<id>.webp
             **{f"public/img/{p.name}": p for p in sorted((HERE / "app" / "public-img").glob("*.webp"))}}
MODEL = "/home/vesopasoftware/conf/web/auth.vesopa.com/nodeapp.conf"  # as PontardaweRFC/website/scripts/remote-install.sh


def yes(test):
    return sh(f"{test} && echo yes || true", check=False) == "yes"


def find(pattern):
    found = sh(f"ls -d {pattern} 2>/dev/null || true").split()
    return sorted({p.split("/")[2] for p in found})


def where(domain):
    return {"web": find(f"/home/*/web/{domain}/public_html"),
            "dns": find(f"/home/*/conf/dns/{domain}.db"),
            "mail": find(f"/home/*/conf/mail/{domain}")}


def account_user():
    """The panel user whose contact email is ACCOUNT, or None."""
    raw = sh(H + "v-list-users json", check=False)
    try:
        users = json.loads(raw)
    except ValueError:
        return None, 0
    found = [u for u, v in users.items() if str(v.get("CONTACT", "")).strip().lower() == ACCOUNT]
    return (found[0] if len(found) == 1 else None), len(found)


def resolves(host):
    try:
        return sorted({a[4][0] for a in socket.getaddrinfo(host, 443, proto=socket.IPPROTO_TCP)})
    except OSError:
        return []


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


def redirect_of(url):
    """(status, Location) without following redirects."""
    try:
        r = urllib.request.build_opener(_NoRedirect).open(urllib.request.Request(url, headers={"User-Agent": "go-site"}), timeout=20)
        return r.status, ""
    except urllib.error.HTTPError as e:
        return e.code, e.headers.get("Location", "")
    except Exception:
        return 0, ""


def mailbox_there(user):
    return yes(H + f"v-list-mail-accounts {user} {DOMAIN} plain 2>/dev/null | cut -f1 | grep -qx {MAILBOX}")


def fix_dns(user, domain):
    """Delete a www A record that sits beside a www CNAME (a name cannot have
    both; the zone will not load). Nothing else is touched."""
    rows = [r.split("\t") for r in sh(H + f"v-list-dns-records {user} {domain} plain", check=False).splitlines()]
    www = [(r[0], r[2]) for r in rows if len(r) > 2 and r[1] == "www"]
    a_ids = [i for i, t in www if t == "A"]
    if not any(t == "CNAME" for _, t in www) or not a_ids:
        print(f"  {domain}: no www A beside a www CNAME; nothing to delete")
        return
    for i in a_ids:
        if not i.isdigit():
            raise SystemExit("! unexpected record id")
        sh(H + f"v-delete-dns-record {user} {domain} {i}")
        print(f"  {domain}: deleted record #{i} (www A); the www CNAME stays")
    sh(H + "v-restart-dns >/dev/null 2>&1 || true", check=False)


def make_mailbox(user):
    """hello@DOMAIN as the panel user; the password is made on the box, emailed
    to ACCOUNT, kept in a mode-600 file, and never printed."""
    note = f"/home/{user}/web/{DOMAIN}/private/{MAILBOX}-mailbox-password.txt"
    sh(f"""set -e
umask 077
pw=$(openssl rand -base64 30 | tr -dc 'A-Za-z0-9' | cut -c1-20)
{H}v-add-mail-account {user} {DOMAIN} {MAILBOX} "$pw" >/dev/null
mkdir -p /home/{user}/web/{DOMAIN}/private
printf '%s\n' "$pw" > {note}; chown {user}:{user} {note}; chmod 600 {note}
if [ -x /usr/sbin/sendmail ]; then
printf 'From: Scrum V website <no-reply@{DOMAIN}>\nTo: {ACCOUNT}\nSubject: Scrum V: the {MAILBOX}@{DOMAIN} mailbox\n\nThe mailbox {MAILBOX}@{DOMAIN} is ready. New website orders, bookings and messages go there.\n\nEmail: {MAILBOX}@{DOMAIN}\nPassword: %s\nMail server (IMAP and SMTP): mail.{DOMAIN}\n\nChange the password in the Vesopa Cloud panel (Mail).\n' "$pw" | /usr/sbin/sendmail -t -i
fi""")
    print(f"  {MAILBOX}@{DOMAIN}: made; password handed to the mail server for {ACCOUNT} (copy in a mode-600 file on the box)")


# Where resend-passwords sends to: the owner sets it themselves as the GitHub
# Actions secret SCRUMV_RESEND_TO (never written in this public repository).
RESEND_TO = os.environ.get("SCRUMV_RESEND_TO", "").strip()
# The outgoing relay (SMTP2GO) bounced mail from no-reply@scrumvcafe.site and
# no-reply@allsportcatering.co.uk on 2026-12-08: send as the Vesopa address
# instead (run as root, so the envelope sender is set too).
RESEND_FROM = ACCOUNT
# Mail log lines: drop date, message id and TLS detail; hide RESEND_TO.
LOGFMT = "sed -E 's/ X=[^ ]+//; s/ CV=yes//' | awk '{{$1=\"\"; $3=\"\"; print \" \"$0}}' | cut -c1-400"


def resend_passwords(user):
    """Re-email the hello@ mailbox password and the first admin password (from
    their mode-600 files on the box) to RESEND_TO. Prints only what was sent
    and the mail log's delivery lines (status and recipient, no content)."""
    if "@" not in RESEND_TO or any(c in RESEND_TO for c in " '\"<>;$`\\"):
        raise SystemExit("! set the GitHub Actions secret SCRUMV_RESEND_TO to the address to send to "
                         "(Settings > Secrets and variables > Actions)")
    box = f"/home/{user}/web/{DOMAIN}/private/{MAILBOX}-mailbox-password.txt"
    adm = f"/home/{user}/web/{DOMAIN}/private/scrumv-data/first-admin-password.txt"
    hide = f"sed 's/{RESEND_TO}/<SCRUMV_RESEND_TO>/g'"
    print("== earlier password emails (mail log, with the relay's answer)")
    log = "$(ls /var/log/exim4/mainlog /var/log/exim/main.log 2>/dev/null | head -1)"
    print(sh(f"f={log}; [ -n \"$f\" ] && grep -E 'no-reply@{DOMAIN}|{ACCOUNT}|{RESEND_TO}' $f | grep -E ' (\\*\\*|==) ' | tail -4 | "
             f"{hide} | {LOGFMT.replace('{{', '{').replace('}}', '}')} || echo '  no mail log found'", check=False) or "  nothing in the mail log")
    print("== re-send")
    out = sh(f"""umask 077
sent=""
body="Passwords for Scrum V Café & Bistro (scrumvcafe.site), sent again because the first emails to {ACCOUNT} did not arrive.\n"
if [ -s {box} ]; then body="$body\nMailbox: {MAILBOX}@{DOMAIN}\nPassword: $(head -1 {box})\nMail server (IMAP and SMTP): mail.{DOMAIN}\n"; sent="$sent mailbox"; fi
if [ -s {adm} ]; then body="$body\nWebsite admin: https://{DOMAIN}/admin\nEmail: {ACCOUNT}\nPassword: $(head -1 {adm})\n"; sent="$sent admin"; fi
[ -z "$sent" ] && {{ echo none; exit 0; }}
body="$body\nChange both after signing in (panel > Mail for the mailbox; Settings in the admin).\n"
printf 'From: Scrum V website <{RESEND_FROM}>\nTo: {RESEND_TO}\nSubject: Scrum V: your passwords (sent again)\nContent-Type: text/plain; charset=utf-8\n\n%b' "$body" | /usr/sbin/sendmail -f {RESEND_FROM} -t -i
echo "$sent"
""", check=False)
    if out.strip() == "none":
        print("  no password files left on the box (both were already changed): use the panel for the mailbox, Forgot password for the admin")
        return
    print(f"  sent from {RESEND_FROM} to <SCRUMV_RESEND_TO>:{out.strip() and ' ' + out.strip()} (handed to the mail server)")
    time.sleep(30)
    print("== delivery of this email (mail log)")
    print(sh(f"f={log}; [ -n \"$f\" ] && grep -E '{RESEND_TO}' $f | grep -E ' (=>|\\*\\*|==) ' | tail -2 | {hide} | "
             f"{LOGFMT.replace('{{', '{').replace('}}', '}')} || true", check=False) or "  nothing logged yet")


def test_mail(user, app, env):
    """Send the app's test email to the admin address the way sign-in codes go
    (as the app's user), then show what the mail log says happened to it."""
    log = "$(ls /var/log/exim4/mainlog /var/log/exim/main.log 2>/dev/null | head -1)"
    start = sh(f"f={log}; [ -n \"$f\" ] && wc -l < $f || echo 0", check=False).strip() or "0"
    out = sh(f"su - {user} -c 'cd {app} && {env} node server.js --test-mail'", check=False)
    print("  " + (out.splitlines()[-1] if out else "test email: no answer"))
    time.sleep(30)
    # Every log line of the messages this test made (its own and any bounce),
    # found by message id; only lines about info@ or this box's sender.
    trace = sh(f"f={log}; [ -n \"$f\" ] || exit 0; tail -n +$(({start}+1)) $f > /tmp/scrumv-mailtest.$$; "
               f"ids=$(grep -E '<= .*({ACCOUNT}|<>|{user}@|{MAILBOX}@{DOMAIN})' /tmp/scrumv-mailtest.$$ | awk '{{print $3}}' | sort -u | tr '\\n' '|' | sed 's/|$//'); "
               f"[ -n \"$ids\" ] && grep -E \" ($ids) \" /tmp/scrumv-mailtest.$$ | grep -vE ' (SMTP connection|no host name)' | "
               "sed -E 's/ X=[^ ]+//g; s/ CV=yes//; s/ P=[^ ]+//; s/ S=[0-9]+//; s/ id=[^ ]+//; s/ T=\"[^\"]*\"//' | "
               "awk '{$1=\"\"; print $0}' | cut -c1-300 | tail -12; rm -f /tmp/scrumv-mailtest.$$", check=False)
    print("  mail log for the test (<= arrived, => delivered, ** bounced, == deferred):")
    print("\n".join("    " + ln.strip() for ln in trace.splitlines()) or "    nothing logged")
    res = trace
    if " => " in f" {res} ":
        print(f"  -> delivered: sign-in codes to {MAILBOX}@{DOMAIN} will arrive")
    elif "**" in res:
        print("  ! bounced: sign-in codes will not arrive (the mail log's answer is above)")


def pm2(user, args):
    """pm2 as the panel user, by name only (never 'restart all')."""
    return f"su - {user} -c 'PM2_HOME=/home/{user}/.pm2 pm2 {args}'"


def pm2_has(user, name):
    return yes(pm2(user, f"describe {name}") + " >/dev/null 2>&1")


def proxy_of(user, domain):
    return sh(H + f"v-list-web-domain {user} {domain} shell 2>/dev/null | awk '/^PROXY:/{{print $2}}'", check=False)


def health():
    return sh(f"curl -s -o /dev/null -w %{{http_code}} http://127.0.0.1:{PORT}/health || true", check=False)


def report(name, w, account):
    owners = set(w["web"]) | set(w["dns"]) | set(w["mail"])
    print(f"== {name}")
    for k in ("web", "dns", "mail"):
        print(f"  {k} on the box: {'yes' if w[k] else 'no'}")
    if owners:
        print(f"  under {ACCOUNT}'s panel user: {'yes' if owners == {account} else 'no'}")
    for h in (name, "www." + name):
        print(f"  {h} resolves to: {', '.join(resolves(h)) or 'nothing'} (the box is {IP})")
    return owners


def dns_records(user, domain):
    print(f"  DNS records (@, www, *) of {domain}:")
    out = sh(H + f"v-list-dns-records {user} {domain} plain | awk '$2==\"@\"||$2==\"www\"||$2==\"*\" {{print \"    #\"$1\" \"$2\" \"$3\" \"$5}}'", check=False)
    print(out or "    none")
    chk = sh(f"command -v named-checkzone >/dev/null && named-checkzone {domain} /home/{user}/conf/dns/{domain}.db 2>&1 | tail -1 || echo 'named-checkzone not installed'", check=False)
    print("    zone check: " + chk)


def nodejs_proxy(user, domain):
    """The panel's NodeJS proxy template and a nodeapp.conf include -> PORT."""
    if proxy_of(user, domain) != "NodeJS":
        sh(H + f"v-change-web-domain-proxy-tpl {user} {domain} NodeJS")
        print(f"  {domain}: proxy template NodeJS")
    conf = f"/home/{user}/conf/web/{domain}/nodeapp.conf"
    if not yes(f"grep -qs '127.0.0.1:{PORT}' {conf}"):
        if not yes(f"[ -f {MODEL} ]"):
            raise SystemExit(f"! no nginx include to copy; point {domain} at 127.0.0.1:{PORT} by hand")
        sh(f"mkdir -p /home/{user}/conf/web/{domain} && sed -E 's/127\\.0\\.0\\.1:[0-9]+/127.0.0.1:{PORT}/g; "
           f"s/localhost:[0-9]+/127.0.0.1:{PORT}/g; s/auth\\.vesopa\\.com/{domain}/g' {MODEL} > {conf}")
        print(f"  {domain}: nginx -> 127.0.0.1:{PORT}")
    else:
        print(f"  {domain}: -> 127.0.0.1:{PORT}")


def certificate(user, domain):
    ssl = lambda: '"yes"' in sh(H + f"v-list-web-domain {user} {domain} json | grep '\"SSL\"' || true", check=False)  # noqa: E731
    if ssl():
        print(f"  {domain} certificate: there")
        return
    for _ in range(8):
        res = sh(H + f"v-add-letsencrypt-domain {user} {domain} www.{domain} no 2>&1 | tail -1", check=False)
        if ssl():
            print(f"  {domain} certificate: issued")
            return
        print(f"  {domain} certificate: not yet ({res[-90:]}); waiting for DNS")
        time.sleep(30)
    raise SystemExit(f"! no certificate: {domain} and www. must resolve to {IP} first. Run again once they do.")


def deploy_app(user):
    base = f"/home/{user}/web/{DOMAIN}/private"
    app, data = f"{base}/nodeapp", f"{base}/scrumv-data"
    old_data = f"/home/{user}/web/{OLD}/private/scrumv-data"
    print("== app")
    mine = pm2_has(user, DOMAIN)
    old = pm2_has(user, OLD)
    if not (mine or old) and yes(f"ss -ltn | grep -q ':{PORT} '"):
        raise SystemExit(f"! port {PORT} is taken by something else; pick another PORT in deploy.py")
    if not yes(f"su - {user} -c 'command -v node' >/dev/null 2>&1"):
        raise SystemExit(f"! node is not on {user}'s PATH")
    stamp = time.strftime("%Y%m%d-%H%M%S")
    for b, tag in ((base, "scrumv-app"), (f"/home/{user}/web/{OLD}/private", "scrumv-app-old")):
        sh(f"cd {b} 2>/dev/null && d=$(ls -d nodeapp scrumv-data 2>/dev/null) && [ -n \"$d\" ] && "
           f"tar -czf /home/{user}/backups/{tag}-{stamp}.tgz $d && chown {user}:{user} /home/{user}/backups/{tag}-{stamp}.tgz || true", check=False)
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for rel, p in APP_FILES.items():
            tar.add(p, arcname=rel)
    sh(f"mkdir -p {app} && cd {app} && tar -xzf - --no-same-owner", data=buf.getvalue())
    # Only a brand-new data folder takes the copy from the old domain (orders, menu).
    if not yes(f"[ -s {data}/site.json ]") and yes(f"[ -s {old_data}/site.json ]"):
        sh(f"mkdir -p {data} && cp -a {old_data}/. {data}/")
        print(f"  data copied from {OLD} (orders, menu); the old copy is left where it was")
    sh(f"mkdir -p {data} && chown -R {user}:{user} {app} {data} && chmod 700 {data} && find {app} -type f -exec chmod 644 {{}} +")
    print(f"  {len(APP_FILES)} files up; data in {data} (mode 700)")

    # Online payment (owner, 2026-12-10): the café's own Stripe secret key, from
    # the Actions secret SCRUMV_STRIPE_SECRET_KEY, goes to {data}/stripe.json
    # (mode 600) over stdin: never on a command line, in a log or in this repo.
    # Unset: whatever is on the server stays (no file = pay on collection only).
    key = os.environ.get("SCRUMV_STRIPE_SECRET_KEY", "").strip()
    if key:
        if not re.fullmatch(r"[sr]k_(test|live)_[A-Za-z0-9]{10,}", key):
            raise SystemExit("! SCRUMV_STRIPE_SECRET_KEY doesn't look like a Stripe secret key (sk_live_... or sk_test_...)")
        sh(f"umask 077 && cat > {data}/stripe.json.new && chown {user}:{user} {data}/stripe.json.new && mv {data}/stripe.json.new {data}/stripe.json",
           data=json.dumps({"secretKey": key}).encode())
        print(f"  online payment: Stripe key in place ({'TEST' if '_test_' in key else 'LIVE'} mode)")
    else:
        print("  online payment: " + ("Stripe key already on the server" if yes(f"[ -s {data}/stripe.json ]") else "off (no SCRUMV_STRIPE_SECRET_KEY): pay on collection only"))

    # The app's settings (sign-in is by the admin password, set below).
    env = f"PORT={PORT} DATA_DIR={data} SITE_URL=https://{DOMAIN} NOTIFY_EMAIL={MAILBOX}@{DOMAIN} ADMIN_EMAILS={MAILBOX}@{DOMAIN}"
    test_mail(user, app, env)

    # Admin password (owner, 2026-12-12: "I want set a password", no emailed codes): from the
    # Actions secret SCRUMV_ADMIN_PASSWORD, handed to the app over stdin, kept only as a scrypt
    # hash in {data}/admin-password.json (mode 600). Applied only when the secret has changed,
    # so a password changed in the admin's Settings stays until the secret is changed again.
    apw = os.environ.get("SCRUMV_ADMIN_PASSWORD", "")
    if apw.strip():
        out = sh(f"su - {user} -c 'cd {app} && {env} node server.js --set-password'", data=apw.strip().encode(), check=False)
        print("  " + (out.strip().splitlines() or ["admin password: no answer"])[-1])
        if "NOT set" in out:
            raise SystemExit("! SCRUMV_ADMIN_PASSWORD is too short (at least 10 characters)")
    else:
        print("  admin password: " + ("one is set on the server" if yes(f"[ -s {data}/admin-password.json ]")
                                       else "NONE SET: add the GitHub secret SCRUMV_ADMIN_PASSWORD and deploy again"))

    if old:
        sh(pm2(user, f"delete {OLD}") + " >/dev/null")
        print(f"  pm2 {OLD}: removed (the same app now runs as {DOMAIN})")
    if mine:
        sh(f"su - {user} -c 'cd {app} && {env} PM2_HOME=/home/{user}/.pm2 pm2 restart {DOMAIN} --update-env' >/dev/null")
        print(f"  pm2 {DOMAIN}: restarted")
    else:
        sh(f"su - {user} -c 'cd {app} && {env} PM2_HOME=/home/{user}/.pm2 pm2 start {app}/server.js --name {DOMAIN} --cwd {app} --max-memory-restart 150M' >/dev/null")
        print(f"  pm2 {DOMAIN}: started")
    sh(pm2(user, "save") + " >/dev/null")

    for d in (DOMAIN, OLD):
        nodejs_proxy(user, d)
    sh(H + "v-restart-proxy >/dev/null 2>&1 || systemctl reload nginx || true; " + H + "v-restart-web >/dev/null 2>&1 || true", check=False)
    code = ""
    for _ in range(10):
        code = health()
        if code == "200":
            break
        time.sleep(2)
    if code != "200":
        raise SystemExit(f"! the app is not answering on {PORT} (pm2 logs {DOMAIN} as {user})")
    print("  health: 200")


def main(mode):
    for rel, p in {**FILES, **APP_FILES}.items():
        if not p.exists():
            raise SystemExit(f"! {rel} missing: run build.py first")
    html = FILES["index.html"].read_text(encoding="utf-8")
    if "{{IMG:" in html:
        raise SystemExit("! index.html still has image tokens: run build.py")
    print(f"== index.html {len(html.encode()) // 1024} KB")

    account, n = account_user()
    print(f"  panel account {ACCOUNT}: {'found' if account else ('none' if n == 0 else f'{n} users share it')}")
    new, old = where(DOMAIN), where(OLD)
    owners = report(DOMAIN, new, account)
    old_owners = report(OLD, old, account)
    if new["dns"]:
        dns_records(new["dns"][0], DOMAIN)
    if new["mail"]:
        print(f"  {MAILBOX}@{DOMAIN}: {'there' if mailbox_there(new['mail'][0]) else 'not on the box'}")
    for h in (DOMAIN, "www." + DOMAIN):
        print(f"  https://{h}/: {status(f'https://{h}/')}")
    for h in (OLD, "www." + OLD):
        c, loc = redirect_of(f"https://{h}/")
        print(f"  https://{h}/: {c}{' -> ' + loc if loc else ''}")
    if account:
        print("== app")
        for name in (DOMAIN, OLD):
            print(f"  pm2 {name}: {'running' if pm2_has(account, name) else 'no'}")
        print(f"  health on {PORT}: {health() or 'no answer'}")
    if mode == "stats":
        stats()
        return
    if mode == "fix-dns":
        if not account or not old["dns"] or set(old["dns"]) != {account}:
            raise SystemExit(f"! {OLD}'s DNS is not under {ACCOUNT}'s panel user")
        print("== fix DNS")
        fix_dns(account, OLD)
        time.sleep(5)
        dns_records(account, OLD)
        return
    if mode == "resend-passwords":
        if not account:
            raise SystemExit(f"! no single panel user has the contact email {ACCOUNT}")
        resend_passwords(account)
        return
    if mode == "test-mail":
        if not account:
            raise SystemExit(f"! no single panel user has the contact email {ACCOUNT}")
        base = f"/home/{account}/web/{DOMAIN}/private"
        print("== test email")
        test_mail(account, f"{base}/nodeapp", f"PORT={PORT} DATA_DIR={base}/scrumv-data SITE_URL=https://{DOMAIN} ADMIN_EMAILS={MAILBOX}@{DOMAIN}")
        return
    if mode != "live":
        return

    if not account:
        raise SystemExit(f"! no single panel user has the contact email {ACCOUNT}; make that account in the panel first")
    for name, o in ((DOMAIN, owners), (OLD, old_owners)):
        if o and o != {account}:
            raise SystemExit(f"! {name}'s web, DNS or mail is under another panel user, not {ACCOUNT}'s. Moving it means "
                             "deleting and re-creating it, which this never does: move it in the panel, then run again")
    if not old["web"]:
        raise SystemExit(f"! {OLD} has no web domain on the box: nothing to forward")
    if not new["mail"]:
        raise SystemExit(f"! {DOMAIN} has no mail domain on the box: add it in the panel (Mail), then run again. Nothing was changed.")
    user = account
    print("== DNS and mail")
    if old["dns"]:
        fix_dns(user, OLD)
    if mailbox_there(user):
        print(f"  {MAILBOX}@{DOMAIN}: there")
    else:
        make_mailbox(user)
    folder = f"/home/{user}/web/{DOMAIN}/public_html"

    print("== domain")
    if new["web"]:
        print(f"  web domain {DOMAIN}: there")
    else:
        sh(H + f"v-add-web-domain {user} {DOMAIN} {IP} yes www.{DOMAIN}")
        print(f"  web domain {DOMAIN}: added (with www.)")
    if new["dns"]:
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
    backup = f"/home/{user}/backups/scrumvcafe-site-{stamp}.tgz"
    sh(f"mkdir -p /home/{user}/backups && chmod 700 /home/{user}/backups && tar -czf {backup} -C {folder} . && chown {user}:{user} {backup}")
    print(f"== backup\n  {backup}")
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for rel, p in FILES.items():
            tar.add(p, arcname=rel)
    sh(f"cd {folder} && tar -xzf - --no-same-owner && chown {user}:{user} {' '.join(FILES)} && chmod 644 {' '.join(FILES)}", data=buf.getvalue())
    print(f"== upload\n  {len(FILES)} file up (public_html; the Node app serves the site)")

    print("== HTTPS")
    certificate(user, DOMAIN)
    certificate(user, OLD)

    deploy_app(user)

    time.sleep(3)
    print("== check")
    bad = 0
    for url in (f"https://{DOMAIN}/", f"https://www.{DOMAIN}/", f"https://{DOMAIN}/api/site",
                f"https://{DOMAIN}/admin", f"https://{DOMAIN}/health"):
        code = status(url)
        bad += code != 200
        print(f"  {url}: {code}")
    if "Scrum V" not in go_site.page(f"https://{DOMAIN}/"):
        bad += 1
        print("  ! the live page is not the café site")
    try:
        cats = [c["cat"] for c in json.loads(go_site.page(f"https://{DOMAIN}/api/site"))["menu"]]
    except Exception as e:  # noqa: BLE001
        cats = [f"unreadable ({e.__class__.__name__})"]
    print(f"  live menu: {', '.join(cats)}")
    if "Loaded Fries" not in cats:
        bad += 1
        print("  ! the live menu is not the café's real menu")
    for h in (OLD, "www." + OLD):
        c, loc = redirect_of(f"https://{h}/menu")
        ok = c == 301 and loc == f"https://{DOMAIN}/menu"
        bad += not ok
        print(f"  https://{h}/menu: {c} -> {loc or 'nothing'}")
    if bad:
        raise SystemExit(f"! {bad} checks failed")
    print(f"  {DOMAIN} is live; {OLD} forwards to it")


# Visits from the web server's own logs (owner, 2026-12-12: "show me website clicks and views").
# Runs on the box, read-only, and prints TOTALS ONLY: the Actions log is public, so no IP
# address, user agent or full referrer ever leaves the server. Bots and the site's own
# checks are left out. Clicks inside the page are not in these logs: the app counts those
# itself (admin, Stats) from 2026-12-12.
STATS_PY = r"""
import glob, gzip, re, collections, datetime, hashlib, os
from urllib.parse import urlsplit
LINE = re.compile(r'^(\S+) \S+ \S+ \[(\d+)/(\w+)/(\d+):[^\]]*\] "(\S+) (\S+)[^"]*" (\d{3}) \S+ "([^"]*)" "([^"]*)"')
BOT = re.compile(r'bot|crawl|spider|slurp|preview|headless|lighthouse|facebookexternalhit|whatsapp|curl|wget|python|go-http|monitor|uptime|scan|httpclient|java/|okhttp|node-fetch|axios|go-site', re.I)
MON = {m: i for i, m in enumerate('Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(), 1)}
files = sorted(set(glob.glob('/var/log/nginx/domains/scrumvcafe.site*') + glob.glob('/var/log/apache2/domains/scrumvcafe.site*')))
files = [f for f in files if 'error' not in f]
allhits = collections.Counter(); fileinfo = []
day = collections.defaultdict(lambda: {'views': 0, 'vis': set(), 'mob': 0, 'orders': 0, 'bookings': 0, 'messages': 0, 'admin': 0})
refs = collections.Counter(); seen = set()
for f in files:
    op = gzip.open if f.endswith('.gz') else open
    try:
        fh = op(f, 'rt', errors='replace')
    except OSError:
        continue
    first = last = ''
    with fh:
        for ln in fh:
            m = LINE.match(ln)
            if not m: continue
            ip, d, mo, y, meth, path, st, ref, ua = m.groups()
            kk = '%s-%02d-%s' % (y, MON.get(mo, 0), d); allhits[kk] += 1
            first = first or kk; last = kk
            key = (ln[:200])
            if key in seen: continue
            seen.add(key)
            if BOT.search(ua) or not ua or ua == '-': continue
            k = '%s-%02d-%s' % (y, MON.get(mo, 0), d)
            p = path.split('?')[0]; ok = st in ('200', '304')
            if meth == 'GET' and p in ('/', '/index.html') and ok:
                r = day[k]; r['views'] += 1
                r['vis'].add(hashlib.sha256((ip + ua).encode()).hexdigest()[:12])
                if re.search(r'Mobile|Android|iPhone', ua): r['mob'] += 1
                h = urlsplit(ref).hostname or ''
                if h and 'scrumvcafe.site' not in h and 'allsportcatering' not in h:
                    refs[re.sub(r'^(www|m|l|lm)\.', '', h)] += 1
            elif meth == 'POST' and st == '200' and p in ('/api/orders', '/api/bookings', '/api/messages'):
                day[k][p.split('/')[-1]] += 1
            elif meth == 'GET' and p in ('/admin', '/admin/') and ok:
                day[k]['admin'] += 1
    fileinfo.append('%s (%d KB, %s to %s)' % (f.rsplit('/', 1)[-1], os.path.getsize(f) // 1024, first or '-', last or '-'))
print('  log files: ' + ('; '.join(fileinfo) or 'none'))
print('  all requests per day, bots included (shows the log is being written): ' + ', '.join('%s %d' % kv for kv in sorted(allhits.items())[-10:]))
if not day:
    print('  no visits found in the logs'); raise SystemExit
tot = collections.Counter(); allvis = set()
print('  %-10s %6s %9s %7s %7s %9s %9s' % ('day', 'views', 'visitors', 'phone%', 'orders', 'bookings', 'messages'))
for k in sorted(day):
    r = day[k]; allvis |= r['vis']
    print('  %-10s %6d %9d %6d%% %7d %9d %9d' % (k, r['views'], len(r['vis']), 100 * r['mob'] // max(1, r['views']), r['orders'], r['bookings'], r['messages']))
    for f in ('views', 'mob', 'orders', 'bookings', 'messages'): tot[f] += r[f]
print('  %-10s %6d %9s %6d%% %7d %9d %9d' % ('TOTAL', tot['views'], '', 100 * tot['mob'] // max(1, tot['views']), tot['orders'], tot['bookings'], tot['messages']))
print('  first day in the logs: %s; days: %d; different visitors over the whole time (approx.): %d' % (min(day), len(day), len(allvis)))
if refs:
    print('  where visitors came from (sites that linked here):')
    for h, n in refs.most_common(10):
        print('    %-30s %d' % (h[:30], n))
"""


def stats():
    print("== visits from the web server logs (totals only; bots left out)")
    print(sh("command -v python3 >/dev/null && python3 - || echo '  python3 is not on the box'", data=STATS_PY.encode()))


if __name__ == "__main__":
    m = sys.argv[1] if len(sys.argv) > 1 else ""
    if m not in ("check", "live", "fix-dns", "resend-passwords", "test-mail", "stats"):
        raise SystemExit(__doc__)
    main(m)
