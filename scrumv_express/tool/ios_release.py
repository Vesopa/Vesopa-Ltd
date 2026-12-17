#!/usr/bin/env python3
"""Signing for the Scrum V Express iPhone app's App Store build.

Reuses Vesopa's App Store Connect tool (vesopa_loyalty/tool/app_store_connect.py):
the same API key, and the same long-lived CI distribution certificate
(ASC_DIST_KEY_PEM), so nothing is revoked and Apple sends no email.

  prepare            make sure the App ID com.vesopaepos.scrumvexpress is
                     registered (no capabilities: the app uses none)
  signing OUT        an App Store profile for this run, the certificate and its
                     key in OUT, and ExportOptions.plist that EXPORTS the .ipa
                     (destination "export"): nothing is uploaded to Apple
  sign-project PBX   manual signing with that profile in the Xcode project
  status             whether App Store Connect has an app record yet
  upload-options OUT UploadOptions.plist (destination "upload") for a TestFlight
                     run the owner asked for; refuses without an app record

It never changes a store listing and never submits for review. A build goes to
App Store Connect (TestFlight) only on a run with "testflight" ticked.
"""
import importlib.util
import json
import plistlib
import re
import sys
from pathlib import Path

BUNDLE = "com.vesopaepos.scrumvexpress"
NAME = "Scrum V Express"
TEAM = "G238FR2ZC9"  # Vesopa's Apple team, as in every venue.json

repo = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("asc", repo / "vesopa_loyalty" / "tool" / "app_store_connect.py")
asc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(asc)


def prepare():
    c = asc.Client()
    asc.ensure_bundle_id(c, BUNDLE, NAME)


def status():
    c = asc.Client()
    app = asc.find_app(c, BUNDLE)
    if app:
        asc.note(f"  App Store Connect app record: {app['attributes']['name']} (Apple ID {app['id']})")
    else:
        asc.note(f"  No App Store Connect app record for {BUNDLE} yet. Make it once by hand before the first upload: "
                 f"Apps > + > New App, iOS, name \"{NAME}\", English (U.K.), bundle ID {BUNDLE}, SKU {BUNDLE}.")
    return app


def upload_options(out_dir):
    """For a TestFlight run only (the owner ticks "testflight"): a copy of
    ExportOptions.plist that UPLOADS the signed build to App Store Connect,
    keeping this run's version and build number. Refuses when there is no app
    record, so nothing is sent anywhere Apple cannot file it."""
    if not status():
        sys.exit("No App Store Connect app record: nothing uploaded.")
    out = Path(out_dir)
    with open(out / "ExportOptions.plist", "rb") as f:
        opts = plistlib.load(f)
    opts.update({"destination": "upload", "uploadSymbols": True, "manageAppVersionAndBuildNumber": False})
    with open(out / "UploadOptions.plist", "wb") as f:
        plistlib.dump(opts, f)


def signing(out_dir):
    import base64

    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    c = asc.Client()
    cert_id = asc.ci_certificate(c, out)
    bundles = [b for b in c.all("/v1/bundleIds", **{"filter[identifier]": BUNDLE}) if b["attributes"]["identifier"] == BUNDLE]
    if not bundles:
        raise SystemExit(f"No App ID {BUNDLE}: run `prepare` first.")
    name = f"{asc.CI_PREFIX} {BUNDLE} cert {cert_id}"
    prof = c.post("/v1/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
        "relationships": {
            "bundleId": {"data": {"type": "bundleIds", "id": bundles[0]["id"]}},
            "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
        },
    }})["data"]
    (out / f"{prof['attributes']['uuid']}.mobileprovision").write_bytes(base64.b64decode(prof["attributes"]["profileContent"]))
    asc.note(f"  App Store profile for {BUNDLE}")
    with open(out / "ExportOptions.plist", "wb") as f:
        plistlib.dump({
            "method": "app-store-connect",
            "destination": "export",
            "teamID": TEAM,
            "signingStyle": "manual",
            "signingCertificate": "Apple Distribution",
            "provisioningProfiles": {BUNDLE: name},
            "uploadSymbols": True,
            "manageAppVersionAndBuildNumber": False,
        }, f)
    (out / "profile_name.txt").write_text(name)


def sign_project(pbx_path, profile_name):
    pbx = Path(pbx_path)
    text = pbx.read_text(encoding="utf-8")
    out, changed = [], 0
    for block in re.split(r"(buildSettings = \{.*?\n\t\t\t\};)", text, flags=re.S):
        m = re.search(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", block) if block.startswith("buildSettings") else None
        if m and m.group(1).strip('"') == BUNDLE:
            block = re.sub(r"\n\t\t\t\tCODE_SIGN_STYLE = [^;]+;", "", block)
            block = re.sub(r"\n\t\t\t\t\"?CODE_SIGN_IDENTITY(\[[^\]]*\])?\"? = [^;]+;", "", block)
            block = re.sub(r"\n\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = [^;]+;", "", block)
            block = re.sub(r"\n\t\t\t\tDEVELOPMENT_TEAM = [^;]+;", "", block)
            block = block.replace("buildSettings = {", (
                "buildSettings = {\n"
                "\t\t\t\tCODE_SIGN_STYLE = Manual;\n"
                "\t\t\t\tCODE_SIGN_IDENTITY = \"Apple Distribution\";\n"
                f"\t\t\t\tDEVELOPMENT_TEAM = {TEAM};\n"
                f"\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = \"{profile_name}\";"
            ), 1)
            changed += 1
        out.append(block)
    if not changed:
        raise SystemExit(f"{pbx}: no build settings for {BUNDLE}")
    pbx.write_text("".join(out), encoding="utf-8")
    asc.note(f"  manual signing on {changed} build configurations")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "prepare":
        prepare()
    elif cmd == "status":
        status()
    elif cmd == "upload-options" and len(sys.argv) == 3:
        upload_options(sys.argv[2])
    elif cmd == "signing" and len(sys.argv) == 3:
        signing(sys.argv[2])
    elif cmd == "sign-project" and len(sys.argv) == 4:
        sign_project(sys.argv[2], sys.argv[3])
    else:
        raise SystemExit(__doc__)
