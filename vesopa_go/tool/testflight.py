"""
Vesopa Go on TestFlight: the Vesopa team (internal testing) and the "Closed
testing" group (external, with a public link to share).

    python vesopa_go/tool/testflight.py prepare
    python vesopa_go/tool/testflight.py signing <out_dir>
    python vesopa_go/tool/testflight.py sign-project <profiles.json>
    python vesopa_go/tool/testflight.py testflight <build>

Run by .github/workflows/go-ios.yml with the App Store Connect key (ASC_KEY_ID,
ASC_ISSUER_ID, ASC_KEY_P8 or ASC_KEY_PATH), the same key as ios-venue-app.yml.
The Apple calls are vesopa_loyalty/tool/app_store_connect.py's own, imported
rather than copied where they fit.

prepare     registers the App ID com.vesopa.go with NFC tag reading (staff cards),
            finds the app record (Apple ID 6827395109) and prints the next free
            build number (`build=N`), and whether Apple has granted Tap to Pay
            on iPhone to the App ID (`taptopay=true|false`): signing with that
            entitlement fails until Apple has. Also switches Push Notifications
            on (`push=true|false`: whether the App ID has it, so whether the
            build keeps aps-environment). The live boxes' extension
            (com.vesopa.go.VesopaLive, ios/VesopaLive) is an App ID of its own,
            registered here too; it needs no capability.
signing     this run's distribution certificate and an App Store profile (a
            development one with ADHOC=1) for the app and for its extension,
            named "Vesopa CI ..." like the venue runs' so each run clears the last.
testflight  waits for the build, fills TestFlight's test information and the
            review contact, gives it to the team, puts it in "Closed testing"
            (made with a public link the first time) and sends it to Beta App
            Review, which Apple needs before anyone outside the team can
            install it. Prints the public link.

Safe to run again: what is already right is left alone.
"""

import base64
import json
import os
import plistlib
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO / "vesopa_loyalty" / "tool"))
import app_store_connect as asc  # noqa: E402

APP_ID = "com.vesopa.go"
# The live boxes on the Lock Screen (ios/VesopaLive): signed on its own.
LIVE_ID = f"{APP_ID}.VesopaLive"
NAME = "Vesopa Go"
TEAM = "G238FR2ZC9"
LOCALE = "en-GB"
PUBLIC_GROUP = "Closed testing"
PBX = REPO / "vesopa_go" / "ios" / "Runner.xcodeproj" / "project.pbxproj"

STORE = {
    "review": {
        "contact_first_name": "Vesopa",
        "contact_last_name": "Support",
        "contact_email": "info@vesopasoftware.com",
        # The owner's number for Apple's reviewers (2026-10-27).
        "contact_phone": "+447848494341",
        "notes": "Vesopa Go is the phone and tablet app for venues that use Vesopa EPOS: orders at the table and the counter, sent to the kitchen, paid by card, QR code or cash, with every sale in the venue's Vesopa back office. No sign-in is needed to review it: on the first screen tap Try the demo, then sign on with staff PIN 1111 (Sam, a manager; 2222 and 3333 are staff). The demo venue runs on the device alone and its payments are pretend, so no real money moves. A real venue signs in with its Vesopa account (Continue with Vesopa) or registers in the app (Register a new venue), where Stripe checks the owner's identity and business. Card payments in a real venue are taken by the venue's payment provider: Tap to Pay on iPhone through Stripe Terminal where it is switched on for the venue, or the venue's Dojo, Stripe or Teya card machine. The app never reads or stores card numbers.",
    },
}
DESCRIPTION = ("Vesopa Go: take orders and payments anywhere in a Vesopa EPOS venue, at the counter or "
               "the table. Seat a table, send the order to the kitchen, split and pay the bill by card or "
               "cash, and see the day's sales. Sign in with the venue's Vesopa account.")
def what_to_test():
    """TestFlight's What to Test, from store/what_to_test.json (2026-11-04: it
    had said 1.2.16 on every build since). A version that file was not written
    for says so, rather than passing an old release's notes off as this one's."""
    notes = json.loads((REPO / "vesopa_go" / "store" / "what_to_test.json").read_text(encoding="utf-8"))
    text = notes["what_to_test"].strip()
    if notes.get("version") != version():
        return f"Vesopa Go {version()}. Notes for {notes.get('version')}: {text}"[:4000]
    return f"Vesopa Go {version()}. {text}"[:4000]


FEEDBACK = "info@vesopasoftware.com"
PRIVACY = "https://go.vesopa.com/privacy/"
MARKETING = "https://go.vesopa.com/"


def version():
    m = re.search(r"^version:\s*([0-9.]+)", (REPO / "vesopa_go" / "pubspec.yaml").read_text(), re.M)
    return m.group(1)


def output(**values):
    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        with open(out, "a") as f:
            f.writelines(f"{k}={v}\n" for k, v in values.items())
    for k, v in values.items():
        print(f"{k}={v}")


def cmd_prepare():
    c = asc.Client()
    asc.note(f"{NAME} ({APP_ID})")
    bundle = asc.ensure_bundle_id(c, APP_ID, NAME)
    asc.ensure_capability(c, bundle, "NFC_TAG_READING")
    # Universal links: a TV's QR (go.vesopa.com/link/?c=...) opens Go itself
    # (owner, 2026-11-18). The domain's apple-app-site-association names this app.
    asc.ensure_capability(c, bundle, "ASSOCIATED_DOMAINS")
    # Notifications for the venue's people (owner, 2026-12-11), by Firebase
    # Cloud Messaging through APNs: the aps-environment entitlement.
    asc.ensure_capability(c, bundle, "PUSH_NOTIFICATIONS")
    asc.ensure_bundle_id(c, LIVE_ID, f"{NAME} Live")
    applepay = ensure_apple_pay(c, bundle)
    caps = {x["attributes"].get("capabilityType") or "" for x in c.all(f"/v1/bundleIds/{bundle['id']}/bundleIdCapabilities")}
    taptopay = any("PROXIMITY" in x or "TAP_TO_PAY" in x for x in caps)
    asc.note(f"  Tap to Pay on iPhone: {'granted' if taptopay else 'not granted to this App ID yet (built without it)'}")
    app = asc.find_app(c, APP_ID)
    if not app:
        msg = (f"There is no app record for {APP_ID} in App Store Connect yet, and Apple's API cannot make one. "
               f"Once, by hand: App Store Connect > Apps > + > New App: platform iOS, name \"{NAME}\", "
               f"primary language English (U.K.), bundle ID {APP_ID} (now in the list), SKU {APP_ID}, "
               "user access Full Access. Then run this workflow again; everything else is done for you.")
        print(f"::error::{msg}" if os.environ.get("GITHUB_OUTPUT") else msg)
        sys.exit(2)
    asc.note(f"  app record: {app['attributes']['name']} (Apple ID {app['id']})")
    build = asc.next_build(c, app["id"], version(), 1)
    asc.note(f"  build number: {build} for version {version()}")
    output(build=build, version=version(), app=app["id"], taptopay=str(taptopay).lower(),
           nfc=str("NFC_TAG_READING" in caps).lower(),
           links=str("ASSOCIATED_DOMAINS" in caps).lower(), applepay=str(applepay).lower(),
           push=str("PUSH_NOTIFICATIONS" in caps).lower())


MERCHANT_ID = "merchant.com.vesopa.go"


def ensure_apple_pay(c, bundle):
    """Apple Pay for the licence card sheet (owner, 2026-11-18): the Merchant
    ID made once, Apple Pay switched on for the App ID and the merchant named
    on it. True only when Apple confirms all three; otherwise the app is built
    without Apple Pay and the card sheet offers the card and Link."""
    try:
        found = [m for m in c.all("/v1/merchantIds", **{"filter[identifier]": MERCHANT_ID})
                 if m["attributes"].get("identifier") == MERCHANT_ID]
        merchant = found[0] if found else c.post("/v1/merchantIds", {"data": {
            "type": "merchantIds", "attributes": {"identifier": MERCHANT_ID, "name": "Vesopa Go"}}})["data"]
        asc.note(f"  Apple Pay merchant: {MERCHANT_ID}{' (made now)' if not found else ''}")
    except asc.AppleError as e:
        asc.note(f"  Apple Pay merchant ID not available through Apple's API: {e.detail()}")
        return False
    asc.ensure_capability(c, bundle, "APPLE_PAY")
    try:
        cap = next((x for x in c.all(f"/v1/bundleIds/{bundle['id']}/bundleIdCapabilities")
                    if x["attributes"].get("capabilityType") == "APPLE_PAY"), None)
        if not cap:
            return False
        linked = c.all(f"/v1/bundleIdCapabilities/{cap['id']}/merchantIds")
        if not any(m["id"] == merchant["id"] for m in linked):
            c.call("POST", f"/v1/bundleIdCapabilities/{cap['id']}/relationships/merchantIds",
                   {"data": [{"type": "merchantIds", "id": merchant["id"]}]})
            asc.note(f"  {MERCHANT_ID} named on {APP_ID}'s Apple Pay")
        return True
    except asc.AppleError as e:
        asc.todo(f"Name {MERCHANT_ID} on {APP_ID}'s Apple Pay (developer.apple.com > Identifiers > {APP_ID} > Apple Pay > Edit): {e.detail()}")
        return False


def cmd_signing(out_dir):
    """The venue runs' signing (app_store_connect.py cmd_signing), for the app
    and its extension."""
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.x509.oid import NameOID

    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    c = asc.Client()

    # ADHOC=1 (2026-11-04): Apple's development entitlement for Tap to Pay on
    # iPhone "only supports development provisioning profiles" on registered
    # devices (App Requirements and Review guide v1.8, p4). So that build is
    # signed as development: an Apple Development certificate from the same
    # long-lived key, and a development profile naming the registered iPhones.
    adhoc = os.environ.get("ADHOC") == "1"
    # One long-lived certificate, never revoked (app_store_connect.py).
    cert = {"id": dev_certificate(c, out) if adhoc else asc.ci_certificate(c, out)}

    devices = []
    if adhoc:
        devices = [d for d in c.all("/v1/devices", **{"filter[platform]": "IOS", "filter[status]": "ENABLED"})]
        # ONLY_UDID (owner, 2026-12-10: "only for this device"): the profile
        # names that one iPhone, so the build installs on nothing else.
        only = os.environ.get("ONLY_UDID", "").strip().upper()
        if only:
            devices = [d for d in devices if d["attributes"].get("udid", "").upper() == only]
            if not devices:
                raise SystemExit(f"The iPhone {only} is not registered (or not enabled): run devices_only with register_udid first.")
        if not devices:
            raise SystemExit("No registered iPhones: register the test iPhone (testflight.py register-device NAME UDID) first.")
        asc.note(f"  {len(devices)} registered device(s): " + ", ".join(d["attributes"]["name"] for d in devices))
    profiles = {}
    for identifier in (APP_ID, LIVE_ID):
        bundles = [b for b in c.all("/v1/bundleIds", **{"filter[identifier]": identifier})
                   if b["attributes"]["identifier"] == identifier]
        if not bundles:
            raise SystemExit(f"No App ID {identifier}: run `prepare` first.")
        name = f"{asc.CI_PREFIX} {identifier} {'adhoc ' if adhoc else ''}cert {cert['id']}"
        rel = {
            "bundleId": {"data": {"type": "bundleIds", "id": bundles[0]["id"]}},
            "certificates": {"data": [{"type": "certificates", "id": cert["id"]}]},
        }
        if adhoc:
            rel["devices"] = {"data": [{"type": "devices", "id": d["id"]} for d in devices]}
            # A new device means a new profile: the last run's, of the same name,
            # goes first (Apple refuses two with one name). By the exact name:
            # Apple's filter may answer with more than was asked for.
            for old in c.all("/v1/profiles", **{"filter[name]": name}):
                if old["attributes"]["name"] != name:
                    continue
                c.delete(f"/v1/profiles/{old['id']}")
                asc.note(f"  replaced the previous {name}")
        prof = c.post("/v1/profiles", {"data": {
            "type": "profiles",
            "attributes": {"name": name, "profileType": "IOS_APP_DEVELOPMENT" if adhoc else "IOS_APP_STORE"},
            "relationships": rel,
        }})["data"]
        (out / f"{prof['attributes']['uuid']}.mobileprovision").write_bytes(base64.b64decode(prof["attributes"]["profileContent"]))
        asc.note(f"  {'Development' if adhoc else 'App Store'} profile for {identifier}")
        profiles[identifier] = name
    with open(out / "ExportOptions.plist", "wb") as f:
        plistlib.dump({
            "method": "debugging" if adhoc else "app-store-connect",
            "destination": "export" if adhoc else "upload", "teamID": TEAM,
            "signingStyle": "manual", "signingCertificate": "Apple Development" if adhoc else "Apple Distribution",
            "provisioningProfiles": profiles, "uploadSymbols": True, "manageAppVersionAndBuildNumber": False,
        }, f)
    (out / "profiles.json").write_text(json.dumps(profiles, indent=2))


def dev_certificate(c, out):
    """An Apple Development certificate from the long-lived CI key
    (ASC_DIST_KEY_PEM), reused while it matches and has a month left; written
    as dist.key.pem and dist.cer so the workflow imports it the same way."""
    import datetime as dt
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.x509.oid import NameOID

    pem = os.environ.get("ASC_DIST_KEY_PEM", "").strip()
    if not pem:
        raise SystemExit("ASC_DIST_KEY_PEM is needed for the development certificate.")
    key = serialization.load_pem_private_key(pem.encode(), password=None)
    mine = key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    soon = dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=30)
    found = None
    for cert in c.all("/v1/certificates", **{"filter[certificateType]": "DEVELOPMENT,IOS_DEVELOPMENT"}):
        der = base64.b64decode(cert["attributes"].get("certificateContent") or "")
        if not der:
            continue
        x = x509.load_der_x509_certificate(der)
        pub = x.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
        if pub == mine and x.not_valid_after_utc > soon:
            found = (cert, der)
            asc.note(f"  development certificate {cert['id']} (reused)")
            break
    if not found:
        csr = x509.CertificateSigningRequestBuilder().subject_name(x509.Name([
            x509.NameAttribute(NameOID.COMMON_NAME, "Vesopa CI Development"),
            x509.NameAttribute(NameOID.COUNTRY_NAME, "GB"),
        ])).sign(key, hashes.SHA256())
        cert = c.post("/v1/certificates", {"data": {"type": "certificates", "attributes": {
            "certificateType": "DEVELOPMENT",
            "csrContent": base64.b64encode(csr.public_bytes(serialization.Encoding.DER)).decode(),
        }}})["data"]
        found = (cert, base64.b64decode(cert["attributes"]["certificateContent"]))
        asc.note(f"  development certificate {cert['id']} (made)")
    (out / "dist.key.pem").write_bytes(key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    (out / "dist.cer").write_bytes(found[1])
    return found[0]["id"]


def cmd_sign_project(profiles_json):
    """Manual signing with this run's profiles, target by target: the app and
    its extension each with its own."""
    IDENTITY = "Apple Development" if os.environ.get("ADHOC") == "1" else "Apple Distribution"
    profiles = json.loads(Path(profiles_json).read_text())
    text = PBX.read_text(encoding="utf-8")
    out, changed, signed = [], 0, set()
    for block in re.split(r"(buildSettings = \{.*?\n\t\t\t\};)", text, flags=re.S):
        m = re.search(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", block) if block.startswith("buildSettings") else None
        ident = m.group(1).strip('"') if m else None
        if ident in profiles:
            for setting in ("CODE_SIGN_STYLE", "DEVELOPMENT_TEAM", "PROVISIONING_PROFILE_SPECIFIER"):
                block = re.sub(rf"\n\t\t\t\t{setting} = [^;]+;", "", block)
            block = re.sub(r"\n\t\t\t\t\"?CODE_SIGN_IDENTITY(\[[^\]]*\])?\"? = [^;]+;", "", block)
            block = block.replace("buildSettings = {", (
                "buildSettings = {\n"
                "\t\t\t\tCODE_SIGN_STYLE = Manual;\n"
                f"\t\t\t\tCODE_SIGN_IDENTITY = \"{IDENTITY}\";\n"
                f"\t\t\t\tDEVELOPMENT_TEAM = {TEAM};\n"
                f"\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = \"{profiles[ident]}\";"), 1)
            changed += 1
            signed.add(ident)
        out.append(block)
    if signed != set(profiles):
        raise SystemExit(f"{PBX}: no build settings for {', '.join(sorted(set(profiles) - signed))}")
    PBX.write_text("".join(out), encoding="utf-8")
    asc.note(f"  manual signing on {changed} build configurations")


def public_group(c, app_id):
    """The external group with the public link, made the first time."""
    for g in c.all(f"/v1/apps/{app_id}/betaGroups"):
        if not g["attributes"].get("isInternalGroup") and g["attributes"].get("name") == PUBLIC_GROUP:
            if not g["attributes"].get("publicLinkEnabled"):
                asc.patch_attributes(c, "betaGroups", g["id"], {"publicLinkEnabled": True}, "public link")
                g = c.get(f"/v1/betaGroups/{g['id']}")["data"]
            return g
    made = c.post("/v1/betaGroups", {"data": {
        "type": "betaGroups",
        "attributes": {"name": PUBLIC_GROUP, "isInternalGroup": False, "publicLinkEnabled": True,
                       "publicLinkLimitEnabled": False, "feedbackEnabled": True},
        "relationships": {"app": {"data": {"type": "apps", "id": app_id}}},
    }})["data"]
    asc.note(f"  TestFlight group \"{PUBLIC_GROUP}\": made, with a public link")
    return made


def cmd_testflight(number):
    c = asc.Client()
    app = asc.find_app(c, APP_ID)
    if not app:
        raise SystemExit(f"No app record for {APP_ID}.")
    build = asc.wait_for_build(c, app["id"], version(), number)
    if build["attributes"].get("usesNonExemptEncryption") is None:
        asc.patch_attributes(c, "builds", build["id"], {"usesNonExemptEncryption": False}, "export compliance")

    try:
        locs = c.all(f"/v1/builds/{build['id']}/betaBuildLocalizations")
        if locs:
            asc.patch_attributes(c, "betaBuildLocalizations", locs[0]["id"], {"whatsNew": what_to_test()}, "What to Test")
        else:
            c.post("/v1/betaBuildLocalizations", {"data": {
                "type": "betaBuildLocalizations", "attributes": {"locale": LOCALE, "whatsNew": what_to_test()},
                "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
    except asc.AppleError as e:
        asc.todo(f"What to Test: {e.detail()}")

    attrs = {"description": DESCRIPTION, "feedbackEmail": FEEDBACK, "marketingUrl": MARKETING, "privacyPolicyUrl": PRIVACY}
    try:
        locs = c.all(f"/v1/apps/{app['id']}/betaAppLocalizations")
        mine = next((x for x in locs if x["attributes"]["locale"] == LOCALE), locs[0] if locs else None)
        if mine:
            asc.patch_attributes(c, "betaAppLocalizations", mine["id"], attrs, "TestFlight test information")
        else:
            c.post("/v1/betaAppLocalizations", {"data": {
                "type": "betaAppLocalizations", "attributes": {"locale": LOCALE, **attrs},
                "relationships": {"app": {"data": {"type": "apps", "id": app["id"]}}}}})
            asc.note("  TestFlight test information: done")
    except asc.AppleError as e:
        asc.todo(f"TestFlight test information: {e.detail()}")
    asc.set_beta_review_details(c, app, STORE)

    team = asc.internal_group(c, app["id"], "Vesopa team")
    if team:
        asc.add_team_as_testers(c, app["id"], team)

    link = None
    try:
        group = public_group(c, app["id"])
        c.post(f"/v1/betaGroups/{group['id']}/relationships/builds", {"data": [{"type": "builds", "id": build["id"]}]})
        asc.note(f"  build added to \"{PUBLIC_GROUP}\"")
        link = group["attributes"].get("publicLink")
    except asc.AppleError as e:
        asc.todo(f"The \"{PUBLIC_GROUP}\" group: {e.detail()}")
    try:
        c.post("/v1/betaAppReviewSubmissions", {"data": {
            "type": "betaAppReviewSubmissions",
            "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
        asc.note("  build sent to Beta App Review (Apple, usually within a day)")
    except asc.AppleError as e:
        if e.status == 409:
            asc.note(f"  Beta App Review: {e.detail()}")
        else:
            asc.todo(f"Send the build to Beta App Review: {e.detail()}")

    if link:
        print(f"\nPublic TestFlight link: {link}")
        summary = os.environ.get("GITHUB_STEP_SUMMARY")
        if summary:
            with open(summary, "a") as f:
                f.write(f"### Public TestFlight link\n\n{link}\n\nIt works for people outside the team once Apple's Beta App Review approves the build.\n\n")
    asc.summary()


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "prepare":
        cmd_prepare()
    elif cmd == "signing" and len(sys.argv) > 2:
        cmd_signing(sys.argv[2])
    elif cmd == "devices":
        c = asc.Client()
        for d in c.all("/v1/devices", **{"filter[platform]": "IOS"}):
            a = d["attributes"]
            print(f"{a['name']}  {a.get('model') or ''}  {a['status']}  {a['udid'][:8]}...")
    elif cmd == "register-device" and len(sys.argv) > 3:
        c = asc.Client()
        c.post("/v1/devices", {"data": {"type": "devices", "attributes": {
            "name": sys.argv[2], "udid": sys.argv[3], "platform": "IOS"}}})
        print(f"registered {sys.argv[2]}")
    elif cmd == "sign-project" and len(sys.argv) > 2:
        cmd_sign_project(sys.argv[2])
    elif cmd == "testflight" and len(sys.argv) > 2:
        cmd_testflight(int(sys.argv[2]))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
