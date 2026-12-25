#!/usr/bin/env python3
"""Signing and TestFlight for the Vesopa Drop iPhone app (copied from
scrumv_express/tool/ios_release.py; Scrum V Express keeps its own).

Reuses Vesopa's App Store Connect tool (vesopa_loyalty/tool/app_store_connect.py):
the same API key, and the same long-lived CI distribution certificate
(ASC_DIST_KEY_PEM), so nothing is revoked and Apple sends no email.

Two targets are signed, each with an App ID and a profile of its own: the app
(com.vesopa.drop) and DropLive (com.vesopa.drop.live), the order's live card on
the Lock Screen.

  prepare            make sure both App IDs are registered, with Push
                     Notifications on for the app (the live card's target needs
                     no capability of its own)
  signing OUT        an App Store profile for each for this run, the certificate
                     and its key in OUT, profiles.json, and ExportOptions.plist
                     that EXPORTS the .ipa (destination "export"): nothing is
                     uploaded to Apple. After prepare: a profile carries only
                     what its App ID had when the profile was made
  sign-project PBX PROFILES
                     manual signing in the Xcode project, each target with its
                     own profile from profiles.json
  check-app APP      a built Runner.app has the live card inside, with the
                     app's own version and build number
  status             whether App Store Connect has an app record yet
  upload-options OUT UploadOptions.plist (destination "upload") for a TestFlight
                     run the owner asked for; refuses without an app record

It never changes a store listing and never submits for review. A build goes to
App Store Connect (TestFlight) only on a run with "testflight" ticked.
"""
import base64
import importlib.util
import json
import os
import plistlib
import re
import sys
from pathlib import Path
from xml.parsers.expat import ExpatError

BUNDLE = "com.vesopa.drop"
LIVE_BUNDLE = f"{BUNDLE}.live"  # the live card's target (ios/DropLive)
LIVE_TARGET = "DropLive"
ENTITLEMENTS = "Runner/Runner.entitlements"  # the app's only: aps-environment
SKU = "VesopaDrop"  # owner, 2026-12-24
NAME = "Vesopa Drop"
TEAM = "G238FR2ZC9"  # Vesopa's Apple team, as in every venue.json

repo = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("asc", repo / "vesopa_loyalty" / "tool" / "app_store_connect.py")
asc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(asc)


def prepare():
    c = asc.Client()
    app = asc.ensure_bundle_id(c, BUNDLE, NAME)
    asc.ensure_bundle_id(c, LIVE_BUNDLE, f"{NAME} Live")
    # Order notifications. ensure_capability only lists a refusal as something
    # to do; here the app could not be signed without it, so stop and say so.
    refused = len(asc.TODO)
    asc.ensure_capability(c, app, "PUSH_NOTIFICATIONS")
    if len(asc.TODO) > refused:
        sys.exit(f"::error::Push Notifications is not on for {BUNDLE}, so the app cannot be signed. Switch it on by hand "
                 f"(developer.apple.com > Certificates, Identifiers & Profiles > Identifiers > {BUNDLE}), then run this again.")


def status():
    c = asc.Client()
    app = asc.find_app(c, BUNDLE)
    if app:
        asc.note(f"  App Store Connect app record: {app['attributes']['name']} (Apple ID {app['id']})")
    else:
        asc.note(f"  No App Store Connect app record for {BUNDLE} yet. Make it once by hand before the first upload: "
                 f"Apps > + > New App, iOS, name \"{NAME}\", English (U.K.), bundle ID {BUNDLE}, SKU {SKU}.")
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


def profile_entitlements(content):
    """What a .mobileprovision allows, or None when it cannot be read. The file
    is a signed envelope with an ordinary plist inside."""
    start, end = content.find(b"<?xml"), content.rfind(b"</plist>")
    try:
        return plistlib.loads(content[start:end + len(b"</plist>")]).get("Entitlements", {}) if 0 <= start < end else None
    except (ValueError, ExpatError):
        return None


def signing(out_dir):
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    c = asc.Client()
    cert_id = asc.ci_certificate(c, out)
    profiles = {}
    for identifier in (BUNDLE, LIVE_BUNDLE):
        # By the exact id: Apple's filter for com.vesopa.drop may answer with
        # com.vesopa.drop.live as well.
        bundles = [b for b in c.all("/v1/bundleIds", **{"filter[identifier]": identifier}) if b["attributes"]["identifier"] == identifier]
        if not bundles:
            raise SystemExit(f"No App ID {identifier}: run `prepare` first.")
        name = f"{asc.CI_PREFIX} {identifier} cert {cert_id}"
        prof = c.post("/v1/profiles", {"data": {
            "type": "profiles",
            "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
            "relationships": {
                "bundleId": {"data": {"type": "bundleIds", "id": bundles[0]["id"]}},
                "certificates": {"data": [{"type": "certificates", "id": cert_id}]},
            },
        }})["data"]
        content = base64.b64decode(prof["attributes"]["profileContent"])
        if identifier == BUNDLE:
            allowed = profile_entitlements(content)
            if allowed is not None and "aps-environment" not in allowed:
                raise SystemExit(f"::error::The profile for {BUNDLE} does not carry Push Notifications: run `prepare`, then `signing` again.")
        (out / f"{prof['attributes']['uuid']}.mobileprovision").write_bytes(content)
        profiles[identifier] = name
        asc.note(f"  App Store profile for {identifier}")
    with open(out / "ExportOptions.plist", "wb") as f:
        plistlib.dump({
            "method": "app-store-connect",
            "destination": "export",
            "teamID": TEAM,
            "signingStyle": "manual",
            "signingCertificate": "Apple Distribution",
            "provisioningProfiles": profiles,
            "uploadSymbols": True,
            "manageAppVersionAndBuildNumber": False,
        }, f)
    (out / "profiles.json").write_text(json.dumps(profiles, indent=2))


def sign_project(pbx_path, profiles_json):
    """Manual signing, target by target. Each build configuration is a
    `buildSettings = { ... };` block and its bundle id says whose it is; a block
    with any other id (RunnerTests) or none is left exactly as it was."""
    pbx = Path(pbx_path)
    profiles = json.loads(Path(profiles_json).read_text(encoding="utf-8"))
    text = pbx.read_text(encoding="utf-8")
    out, changed = [], dict.fromkeys((BUNDLE, LIVE_BUNDLE), 0)
    for block in re.split(r"(buildSettings = \{.*?\n\t\t\t\};)", text, flags=re.S):
        m = re.search(r"PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);", block) if block.startswith("buildSettings") else None
        ident = m.group(1).strip('"') if m else None
        if ident in changed:
            if ident not in profiles:
                raise SystemExit(f"{profiles_json}: no profile for {ident}")
            entitled = re.search(r"\n\t\t\t\t\"?CODE_SIGN_ENTITLEMENTS\b", block)
            if entitled and ident == LIVE_BUNDLE:
                raise SystemExit(f"{pbx}: {LIVE_TARGET} asks for entitlements, but its App ID has no capability to allow them. "
                                 "Signing would fail: switch the capability on in `prepare` first.")
            for setting in ("CODE_SIGN_STYLE", "PROVISIONING_PROFILE_SPECIFIER", "DEVELOPMENT_TEAM"):
                block = re.sub(rf"\n\t\t\t\t{setting} = [^;]+;", "", block)
            block = re.sub(r"\n\t\t\t\t\"?CODE_SIGN_IDENTITY(\[[^\]]*\])?\"? = [^;]+;", "", block)
            block = block.replace("buildSettings = {", (
                "buildSettings = {\n"
                "\t\t\t\tCODE_SIGN_STYLE = Manual;\n"
                "\t\t\t\tCODE_SIGN_IDENTITY = \"Apple Distribution\";\n"
                f"\t\t\t\tDEVELOPMENT_TEAM = {TEAM};\n"
                f"\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = \"{profiles[ident]}\";"
                + (f"\n\t\t\t\tCODE_SIGN_ENTITLEMENTS = {ENTITLEMENTS};" if ident == BUNDLE and not entitled else "")
            ), 1)
            changed[ident] += 1
        out.append(block)
    missing = [ident for ident, n in changed.items() if not n]
    if missing:
        raise SystemExit(f"{pbx}: no build settings for {', '.join(missing)}")
    pbx.write_text("".join(out), encoding="utf-8")
    for ident, n in changed.items():
        asc.note(f"  {ident}: manual signing on {n} build configurations")


def check_app(app_path):
    """A Runner.app with no live card inside still builds, installs and runs, and
    Apple refuses an extension whose version or build differs from the app's:
    both are looked at in what was really built."""
    app = Path(app_path)
    live = app / "PlugIns" / f"{LIVE_TARGET}.appex"
    if not (live / LIVE_TARGET).is_file():
        raise SystemExit(f"::error::{live} is not there: the live card ({LIVE_TARGET}) was not built into the app.")
    with open(app / "Info.plist", "rb") as f:
        a = plistlib.load(f)
    with open(live / "Info.plist", "rb") as f:
        b = plistlib.load(f)
    wrong = []
    for key, want in (("CFBundleIdentifier", (BUNDLE, LIVE_BUNDLE)), ("CFBundleShortVersionString", None), ("CFBundleVersion", None)):
        got = (a.get(key), b.get(key))
        asc.note(f"  {key}: app {got[0]}, live card {got[1]}")
        if got != want if want else (not got[0] or got[0] != got[1]):
            wrong.append(f"{key} (app {got[0]}, live card {got[1]})")
    if wrong:
        raise SystemExit(f"::error::Wrong in the built app: {'; '.join(wrong)}")


# TestFlight for people outside the team (owner, 2026-12-19: "Create a
# shareable link for my client, use info@vesopasoftware.com"). The same steps
# as vesopa_go/tool/testflight.py: test information, the review contact, the
# build in an external group with a public link, then Beta App Review, which
# Apple needs before anyone outside the team can install it. Never submits to
# the App Store, never changes the store listing.
LOCALE = "en-GB"
PUBLIC_GROUP = "Client testing"
FEEDBACK = "info@vesopasoftware.com"
PRIVACY = "https://vesopasoftware.com/apps/vesopa-drop"
MARKETING = "https://vesopasoftware.com/apps/vesopa-drop"
DESCRIPTION = ("Vesopa Drop: order food for delivery or collection from local restaurants that use Vesopa EPOS. "
               "Browse menus, check that a restaurant delivers to your postcode, pay for a delivery by card on the "
               "restaurant's secure page or in cash, or pay when you collect, and follow your order live. An account is optional.")
WHAT_TO_TEST = ("Browse a restaurant, add dishes, and check out for collection or delivery (try your postcode). "
                "On the order's page tap Turn on under \"Get live updates on this order\", allow notifications and lock "
                "the device: the live card on the Lock Screen moves as the restaurant accepts the order and has it "
                "ready. Order notifications on the Account tab turns them off. On an iPad try it upright, on its side, "
                "in Split View and in a small window. Try the Account tab: sign in with an emailed code, save an "
                "address, sign out, and delete the account. Tell us anything that looks wrong.")
STORE = {"review": {
    "contact_first_name": "Vesopa",
    "contact_last_name": "Support",
    "contact_email": FEEDBACK,
    # The owner's number for Apple's reviewers (as in vesopa_go/tool/testflight.py).
    "contact_phone": "+447848494341",
    "notes": ("No sign-in is needed to order: browse a restaurant, add to the basket and order for collection "
              "(choose Collection; it is paid for when it is collected; please name the order \"App Review\"). "
              "Orders go to a real restaurant, which makes them. Card payment is for deliveries, and opens the "
              "restaurant's own payment provider's secure page. The account is optional: on the Account tab enter "
              "any email address you can read and type the 6-digit code we email. Delete my account is on the same "
              "tab.\n\n"
              # Word for word as in store/README.md, "Review access".
              "Live order updates: after you order, the order's page opens. On that page tap Turn on under \"Get live "
              "updates on this order\" and allow notifications: the order's live card is then on the Lock Screen (iOS "
              "16.2 or later, iPadOS 17 or later) and in the Dynamic Island. Lock the device: the card moves, with an "
              "alert, when the restaurant accepts the order and when it is ready. Notifications are optional, only "
              "about that order, and can be turned off on the Account tab. On iPad the app works in every "
              "orientation, Split View, Slide Over and Stage Manager."),
}}


def app_version():
    m = re.search(r"^version:\s*([0-9.]+)", (repo / "vesopa_drop" / "pubspec.yaml").read_text(), re.M)
    return m.group(1)


def public_group(c, app_id):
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



def add_team(c, group):
    """Each App Store Connect user who can see this app, into the internal
    group. Never prints an email address (the Actions logs are public)."""
    try:
        users = c.all("/v1/users", limit="200")
        present = {t["attributes"].get("email", "").lower() for t in c.all(f"/v1/betaGroups/{group['id']}/betaTesters")}
    except asc.AppleError as e:
        asc.todo(f"Internal testers: could not list the team ({e.detail()})")
        return
    added = skipped = 0
    for u in users:
        a = u["attributes"]
        email = (a.get("username") or a.get("email") or "").lower()
        if not email or email in present:
            continue
        try:
            c.post("/v1/betaTesters", {"data": {
                "type": "betaTesters",
                "attributes": {"email": email, "firstName": a.get("firstName", ""), "lastName": a.get("lastName", "")},
                "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}},
            }})
            added += 1
        except asc.AppleError:
            skipped += 1  # e.g. a user who cannot see this app
    asc.note(f"  internal testers: {added} added, {len(present)} already there, {skipped} could not be added")

def testflight(number):
    c = asc.Client()
    app = asc.find_app(c, BUNDLE)
    if not app:
        sys.exit(f"No App Store Connect app record for {BUNDLE}.")
    build = asc.wait_for_build(c, app["id"], app_version(), number)
    if build["attributes"].get("usesNonExemptEncryption") is None:
        asc.patch_attributes(c, "builds", build["id"], {"usesNonExemptEncryption": False}, "export compliance")
    try:
        locs = c.all(f"/v1/builds/{build['id']}/betaBuildLocalizations")
        if locs:
            asc.patch_attributes(c, "betaBuildLocalizations", locs[0]["id"], {"whatsNew": WHAT_TO_TEST}, "What to Test")
        else:
            c.post("/v1/betaBuildLocalizations", {"data": {
                "type": "betaBuildLocalizations", "attributes": {"locale": LOCALE, "whatsNew": WHAT_TO_TEST},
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

    # Everyone on the App Store Connect team (owner, 2026-12-19: the client,
    # invited by the owner by hand in Users and Access with access to this app
    # only) as internal testers: no Beta App Review, so they can install today.
    # Their emails stay in App Store Connect; this prints only counts.
    team = asc.internal_group(c, app["id"], "Vesopa team")
    if team:
        add_team(c, team)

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


# Only Vesopa's own addresses may be invited from the public Actions logs
# (owner, 2026-12-19: info@vesopasoftware.com for the client's testing).
INVITABLE = {"info@vesopasoftware.com"}


def invite(email):
    """An App Store Connect invitation (Developer role, this app only, no
    certificates) so the person can be an internal tester without Beta App
    Review. Already on the team: nothing to do; the testflight step adds them."""
    email = email.strip().lower()
    if email not in INVITABLE:
        sys.exit("Only Vesopa's own addresses are invited from here; invite others by hand in Users and Access.")
    c = asc.Client()
    app = asc.find_app(c, BUNDLE)
    if not app:
        sys.exit(f"No App Store Connect app record for {BUNDLE}.")
    for u in c.all("/v1/users", limit="200"):
        if (u["attributes"].get("username") or "").lower() == email:
            asc.note(f"  {email} is already on the App Store Connect team")
            return
    for i in c.all("/v1/userInvitations", limit="200"):
        if (i["attributes"].get("email") or "").lower() == email:
            asc.note(f"  {email} already has an invitation waiting: accept it from Apple's email")
            return
    c.post("/v1/userInvitations", {"data": {
        "type": "userInvitations",
        "attributes": {"email": email, "firstName": "Vesopa", "lastName": "Testing", "roles": ["DEVELOPER"],
                       "allAppsVisible": False, "provisioningAllowed": False},
        "relationships": {"visibleApps": {"data": [{"type": "apps", "id": app["id"]}]}},
    }})
    asc.note(f"  invitation sent to {email} (App Store Connect, Developer, Vesopa Drop only)")


def beta_status():
    """Read only: each recent build's processing and TestFlight state (internal,
    external / Beta App Review) and the public link. Changes nothing."""
    c = asc.Client()
    app = asc.find_app(c, BUNDLE)
    if not app:
        sys.exit(f"No App Store Connect app record for {BUNDLE}.")
    lines = []
    for b in c.get("/v1/builds", **{"filter[app]": app["id"], "sort": "-uploadedDate", "limit": "5",
                                     "include": "buildBetaDetail,betaAppReviewSubmission"}).get("data", []):
        a = b["attributes"]
        detail = c.get(f"/v1/builds/{b['id']}/buildBetaDetail").get("data") or {}
        da = detail.get("attributes", {})
        try:
            sub = (c.get(f"/v1/builds/{b['id']}/betaAppReviewSubmission").get("data") or {}).get("attributes", {})
        except asc.AppleError:
            sub = {}
        lines.append(f"build {a.get('version')}: processing {a.get('processingState')}, "
                     f"internal {da.get('internalBuildState')}, external {da.get('externalBuildState')}, "
                     f"Beta App Review {sub.get('betaReviewState', 'not sent')}")
    for g in c.all(f"/v1/apps/{app['id']}/betaGroups"):
        ga = g["attributes"]
        if not ga.get("isInternalGroup"):
            lines.append(f"group {ga.get('name')}: public link {'on' if ga.get('publicLinkEnabled') else 'off'} {ga.get('publicLink') or ''}")
    out = "\n".join(lines)
    print(out)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write("### TestFlight status\n\n```\n" + out + "\n```\n")

if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "prepare":
        prepare()
    elif cmd == "status":
        status()
    elif cmd == "beta-status":
        beta_status()
    elif cmd == "invite" and len(sys.argv) == 3:
        invite(sys.argv[2])
    elif cmd == "testflight" and len(sys.argv) == 3:
        testflight(sys.argv[2])
    elif cmd == "upload-options" and len(sys.argv) == 3:
        upload_options(sys.argv[2])
    elif cmd == "signing" and len(sys.argv) == 3:
        signing(sys.argv[2])
    elif cmd == "sign-project" and len(sys.argv) == 4:
        sign_project(sys.argv[2], sys.argv[3])
    elif cmd == "check-app" and len(sys.argv) == 3:
        check_app(sys.argv[2])
    else:
        raise SystemExit(__doc__)
