"""Build a new Vesopa Reader Sim and put it on go.vesopa.com/install.

    python nfc_magstripe_qr_bluetooth_mock_input_for_vesopaGo/tool/release.py            next patch: 1.0.1 -> 1.0.2
    python nfc_magstripe_qr_bluetooth_mock_input_for_vesopaGo/tool/release.py --minor    1.0.2 -> 1.1.0
    python nfc_magstripe_qr_bluetooth_mock_input_for_vesopaGo/tool/release.py --no-publish   build only

Owner, 2026-12-15: "from now on upload the test app to the go.vesopa.com as well
and update Android versions properly". Every release:
  1. raises the version in pubspec.yaml, and always the build number (Android's
     versionCode), so a new APK installs over the old one; writes lib/version.dart
     so the app shows the same version;
  2. copies the app to a short path (E:\\work\\rsim, else %TEMP%\\rsim) and builds
     the release APK there: this folder's long name takes the plugins' build paths
     past Windows' 260-character limit;
  3. keeps dist/VesopaReaderSim-<version>-<build>.apk;
  4. publishes it with vesopa_go/tool/publish_install.py (its section of
     go.vesopa.com/install, version shown) and prints the link with the version.
Commit pubspec.yaml, lib/version.dart and vesopa_go/web/site/install/index.html afterwards.
"""
import os
import pathlib
import re
import shutil
import subprocess
import sys

APP = pathlib.Path(__file__).resolve().parents[1]
REPO = APP.parent
PUBSPEC = APP / "pubspec.yaml"
VERSION_DART = APP / "lib" / "version.dart"


def short_dir():
    if pathlib.Path("E:/").exists():
        return pathlib.Path("E:/work/rsim")
    return pathlib.Path(os.environ.get("TEMP", "C:/Temp")) / "rsim"


def bump(minor=False):
    raw = PUBSPEC.read_bytes().decode("utf-8")
    m = re.search(r"^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$", raw, re.M)
    if not m:
        raise SystemExit("! pubspec.yaml has no version: X.Y.Z+N line")
    major, mi, patch, build = (int(x) for x in m.groups())
    mi, patch = (mi + 1, 0) if minor else (mi, patch + 1)
    version, build = f"{major}.{mi}.{patch}", build + 1
    raw = raw[: m.start()] + f"version: {version}+{build}" + raw[m.end():]
    PUBSPEC.write_bytes(raw.encode("utf-8"))
    nl = "\n"
    VERSION_DART.write_bytes((
        "/// Written by tool/release.py from pubspec.yaml's version: do not edit by hand." + nl
        + f"const simAppVersion = '{version}';" + nl
        + f"const simAppBuild = {build};" + nl
    ).encode("utf-8"))
    return version, build


def build_apk(version, build):
    work = short_dir()
    work.parent.mkdir(parents=True, exist_ok=True)
    r = subprocess.run(["robocopy", str(APP), str(work), "/MIR", "/XD", "build", ".dart_tool", ".idea", "/NFL", "/NDL", "/NJH", "/NJS", "/NP"])
    if r.returncode >= 8:
        raise SystemExit(f"! robocopy failed ({r.returncode})")
    env = dict(os.environ)
    if pathlib.Path("E:/").exists():
        env.setdefault("PUB_CACHE", "E:/caches/pub")
        env.setdefault("GRADLE_USER_HOME", "E:/caches/gradle")
        tmp = pathlib.Path("E:/caches/gtmp")
        tmp.mkdir(parents=True, exist_ok=True)
        # The office PC's Gradle loopback fix: Java's pipes in a plain folder.
        env.setdefault("JAVA_TOOL_OPTIONS", f"-Djdk.net.unixdomain.tmpdir={tmp.as_posix()} -Djava.io.tmpdir={tmp.as_posix()}")
    flutter = shutil.which("flutter") or shutil.which("flutter.bat")
    if not flutter:
        raise SystemExit("! flutter is not on PATH")
    print(f"== building {version} ({build}) in {work}")
    r = subprocess.run([flutter, "build", "apk", "--release", "--build-name", version, "--build-number", str(build)], cwd=work, env=env)
    if r.returncode:
        raise SystemExit(f"! flutter build failed ({r.returncode})")
    out = work / "build" / "app" / "outputs" / "flutter-apk" / "app-release.apk"
    dist = REPO / "dist"
    dist.mkdir(exist_ok=True)
    apk = dist / f"VesopaReaderSim-{version}-{build}.apk"
    shutil.copy2(out, apk)
    print(f"  {apk} ({apk.stat().st_size / 1e6:.1f} MB)")
    return apk


def main():
    args = sys.argv[1:]
    version, build = bump(minor="--minor" in args)
    print(f"== Vesopa Reader Sim {version} ({build})")
    apk = build_apk(version, build)
    if "--no-publish" in args:
        return
    publisher = REPO / "vesopa_go" / "tool" / "publish_install.py"
    r = subprocess.run([sys.executable, str(publisher), str(apk)], cwd=REPO)
    if r.returncode:
        raise SystemExit(f"! publishing failed ({r.returncode}); the APK is in dist/")


if __name__ == "__main__":
    main()
