"""Put a development build of Vesopa Go on go.vesopa.com/install, showing its version.

    python vesopa_go/tool/publish_install.py path/to/VesopaGo.ipa
    python vesopa_go/tool/publish_install.py --testflight <version> <build>
    python vesopa_go/tool/publish_install.py path/to/VesopaGo-<version>-<build>.apk
    python vesopa_go/tool/publish_install.py path/to/VesopaReaderSim-<version>-<build>.apk

The version comes from the IPA itself, so the page, the manifest and the link
cannot disagree with what installs (owner, 2026-11-07: "in the link always show
the app version"). The IPA comes from go-ios.yml with adhoc=true. Nothing is
deleted; the old IPA is replaced. Prints the link to send, with its version.
"""
import os
import pathlib
import plistlib
import re
import sys
import zipfile

# On GitHub (go-android.yml with install_page): the runner's ssh with the
# workflow's askpass. On the office PC: password SSH from .env.claude.
CI = bool(os.environ.get("GITHUB_ACTIONS"))
if not CI:
    sys.argv.append("--local")
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import go_site  # noqa: E402
if not CI:
    sys.path.insert(0, str(go_site.REPO / "tool"))
    import deploy_pontardawe_app as app  # noqa: E402  (the server login, from a worktree too)


def connect():
    if not CI:
        go_site._client = app.vesopa_ssh.connect()

INSTALL = go_site.SITE / "install"


def version_of(ipa):
    with zipfile.ZipFile(ipa) as z:
        name = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
        info = plistlib.loads(z.read(name))
    return info["CFBundleShortVersionString"], info["CFBundleVersion"]


def stamp(path, pairs):
    raw = path.read_bytes().decode("utf-8")
    for pattern, new in pairs:
        raw, n = re.subn(pattern, new, raw)
        if n < 1:
            raise SystemExit(f"! {path.name}: {pattern} not found")
    path.write_bytes(raw.encode("utf-8"))


def apk_version(apk):
    """VesopaGo-<version>-<build>.apk, as go-android.yml names it."""
    m = re.fullmatch(r"VesopaGo-([0-9.]+)-([0-9]+)\.apk", apk.name)
    if not m:
        raise SystemExit(f"! {apk.name}: expected VesopaGo-<version>-<build>.apk from go-android.yml")
    return m.group(1), m.group(2)


def publish_apk(apk):
    """The Android build (go-android.yml's vesopa-go-apk artifact) beside the iPhone one, for phones and Android TV."""
    version, build = apk_version(apk)
    shown = f"{version} ({build})"
    print(f"== Vesopa Go {shown} for Android")
    # The live page's other labels (iPhone, TestFlight) are kept, not reset to the repo's.
    connect()
    _, live_folder = go_site.where()
    merged, _ = go_site.keep_live_labels("install/index.html", (INSTALL / "index.html").read_bytes(), live_folder)
    (INSTALL / "index.html").write_bytes(merged)
    stamp(INSTALL / "index.html", [
        (r'<p class="version-android">[^<]*</p>', f'<p class="version-android">Version {shown}</p>'),
        # Android TV takes the same APK (it has the TV launcher entry).
        (r'<p class="version-tv">[^<]*</p>', f'<p class="version-tv">Version {shown}</p>'),
    ])
    connect()
    user, folder = go_site.where()
    target = f"{folder}/install"
    go_site.sh(f"mkdir -p {target} && cat > {target}/VesopaGo.apk.new && mv {target}/VesopaGo.apk.new {target}/VesopaGo.apk", data=apk.read_bytes())
    go_site.sh(f"cat > {target}/index.html", data=(INSTALL / "index.html").read_bytes())
    go_site.sh(f"chown -R {user}:{user} {target} && chmod 644 {target}/*")
    print("  page:", go_site.status(f"https://{go_site.DOMAIN}/install/"), " apk:", go_site.status(f"https://{go_site.DOMAIN}/install/VesopaGo.apk"))
    print(f"Vesopa Go {shown} for Android: https://{go_site.DOMAIN}/install/?android={version}")


def publish_reader_sim(apk):
    """Vesopa Reader Sim (nfc_magstripe_qr_bluetooth_mock_input_for_vesopaGo/, an Android
    phone acting as a Vesopa Reader), in its own section of the page. Its tool/release.py
    builds it and calls this."""
    m = re.fullmatch(r"VesopaReaderSim-([0-9.]+)-([0-9]+)\.apk", apk.name)
    if not m:
        raise SystemExit(f"! {apk.name}: expected VesopaReaderSim-<version>-<build>.apk")
    version, build = m.group(1), m.group(2)
    shown = f"{version} ({build})"
    print(f"== Vesopa Reader Sim {shown}")
    stamp(INSTALL / "index.html", [
        (r'<p class="version-readersim">[^<]*</p>', f'<p class="version-readersim">Version {shown}</p>'),
    ])
    connect()
    user, folder = go_site.where()
    target = f"{folder}/install"
    go_site.sh(f"mkdir -p {target} && cat > {target}/VesopaReaderSim.apk.new && mv {target}/VesopaReaderSim.apk.new {target}/VesopaReaderSim.apk", data=apk.read_bytes())
    go_site.sh(f"cat > {target}/index.html", data=(INSTALL / "index.html").read_bytes())
    go_site.sh(f"chown -R {user}:{user} {target} && chmod 644 {target}/*")
    print("  page:", go_site.status(f"https://{go_site.DOMAIN}/install/"), " apk:", go_site.status(f"https://{go_site.DOMAIN}/install/VesopaReaderSim.apk"))
    print(f"Vesopa Reader Sim {shown}: https://{go_site.DOMAIN}/install/?readersim={version}")


def publish_testflight(version, build):
    """The TestFlight version on the iPhone section (iOS - Vesopa Go, 2026-12-21).

    Stamped into the LIVE page, so the Android, TV and test-IPA versions the
    other runs stamped there stay as they are; the repo's copy is the
    fallback for a page that has no TestFlight line yet.
    """
    shown = f"{version} ({build})"
    print(f"== Vesopa Go {shown} on TestFlight")
    connect()
    user, folder = go_site.where()
    target = f"{folder}/install"
    text, _ = go_site.keep_live_labels("install/index.html", (INSTALL / "index.html").read_bytes(), folder)
    html = text.decode("utf-8")
    html, n = re.subn(r'<p class="version-testflight">[^<]*</p>', f'<p class="version-testflight">Version {shown}</p>', html)
    if n < 1:
        raise SystemExit("! install/index.html has no version-testflight line")
    go_site.sh(f"cat > {target}/index.html", data=html.encode("utf-8"))
    go_site.sh(f"chown {user}:{user} {target}/index.html && chmod 644 {target}/index.html")
    print("  page:", go_site.status(f"https://{go_site.DOMAIN}/install/"))


def main():
    if "--testflight" in sys.argv:
        args = [a for a in sys.argv[1:] if not a.startswith("--")]
        return publish_testflight(args[0], args[1])
    path = pathlib.Path(next(a for a in sys.argv[1:] if not a.startswith("--")))
    if path.name.startswith("VesopaReaderSim-"):
        return publish_reader_sim(path)
    if path.suffix.lower() == ".apk":
        return publish_apk(path)
    ipa = path
    version, build = version_of(ipa)
    shown = f"{version} ({build})"
    print(f"== Vesopa Go {shown}")
    # The live page's other labels (Android, TV, TestFlight) are kept, as publish_apk does.
    connect()
    _, live_folder = go_site.where()
    merged, _ = go_site.keep_live_labels("install/index.html", (INSTALL / "index.html").read_bytes(), live_folder)
    (INSTALL / "index.html").write_bytes(merged)
    stamp(INSTALL / "index.html", [
        (r'<p class="version">[^<]*</p>', f'<p class="version">Version {shown}</p>'),
    ])
    stamp(INSTALL / "manifest.plist", [
        (r"(<key>bundle-version</key><string>)[^<]*", rf"\g<1>{version}"),
        (r"(<key>title</key><string>)[^<]*", rf"\g<1>Vesopa Go {version} (test)"),
    ])
    connect()
    user, folder = go_site.where()
    target = f"{folder}/install"
    go_site.sh(f"mkdir -p {target} && cat > {target}/VesopaGo.ipa.new && mv {target}/VesopaGo.ipa.new {target}/VesopaGo.ipa", data=ipa.read_bytes())
    for name in ("index.html", "manifest.plist"):
        go_site.sh(f"cat > {target}/{name}", data=(INSTALL / name).read_bytes())
    go_site.sh(f"chown -R {user}:{user} {target} && chmod 644 {target}/*")
    print("  page:", go_site.status(f"https://{go_site.DOMAIN}/install/"), " ipa:", go_site.status(f"https://{go_site.DOMAIN}/install/VesopaGo.ipa"))
    print(f"Vesopa Go {shown}: https://{go_site.DOMAIN}/install/?v={version}")


if __name__ == "__main__":
    main()
