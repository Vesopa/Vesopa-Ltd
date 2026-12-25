"""Apple's "Pass Type ID with NFC" certificate for a Wallet pass type.

Wallet refuses a Hold Near Reader card signed with the ordinary certificate.
Uses the one already there, or asks for one with CSR_FILE, the request made with
the key every pass is signed with (Vesopa-Keys; never in the repository). Never
revokes anything. Run by .github/workflows/print-profile-cert.yml.

    PASS_TYPE=pass.com.example CSR_FILE=pass.csr nfc_certificate.py <out.cer>

Without CSR_FILE it only says which certificates there are, and asks for none.
"""
import base64, datetime, json, os, pathlib, sys, time, urllib.error, urllib.parse, urllib.request
import jwt

now = int(time.time())
token = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 900, "aud": "appstoreconnect-v1"},
                   os.environ["ASC_KEY_P8"], algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})
KIND = "PASS_TYPE_ID_WITH_NFC"


def call(method, path, body=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                 data=json.dumps(body).encode() if body else None,
                                 headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        print("Apple said:", method, path.split("?")[0], e.code, e.read().decode()[:1200])
        sys.exit(1)


want = os.environ["PASS_TYPE"]
ids = call("GET", "/v1/passTypeIds?limit=200")["data"]
print("pass types:", ", ".join(sorted(i["attributes"]["identifier"] for i in ids)))
mine = next((i for i in ids if i["attributes"]["identifier"] == want), None)
if not mine:
    sys.exit(f"{want} is not a pass type on this account")
today = datetime.date.today().isoformat()
cert = None
for c in call("GET", f"/v1/passTypeIds/{mine['id']}/certificates?limit=50")["data"]:
    a = c["attributes"]
    print("  has", a["certificateType"], "until", a["expirationDate"][:10])
    if a["certificateType"] == KIND and a["expirationDate"][:10] > today:
        cert = a
if not os.environ.get("CSR_FILE"):
    print("Apple's NFC certificate:", "there" if cert else "none yet, so no iPhone can show Hold Near Reader")
    sys.exit(0)
if cert:
    print("using the NFC certificate already there")
else:
    cert = call("POST", "/v1/certificates", {"data": {
        "type": "certificates",
        "attributes": {"certificateType": KIND, "csrContent": pathlib.Path(os.environ["CSR_FILE"]).read_text()},
        "relationships": {"passTypeId": {"data": {"type": "passTypeIds", "id": mine["id"]}}}}})["data"]["attributes"]
    print("made", cert["certificateType"], cert["name"], "until", cert["expirationDate"])
pathlib.Path(sys.argv[1]).write_bytes(base64.b64decode(cert["certificateContent"]))
