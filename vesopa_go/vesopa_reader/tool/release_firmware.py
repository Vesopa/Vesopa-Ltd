"""Sign a Vesopa Reader firmware build, ready for updates over Wi-Fi.

    python vesopa_go/vesopa_reader/tool/release_firmware.py --run <GitHub run id> --notes "What is new"
    python vesopa_go/vesopa_reader/tool/release_firmware.py --bin vesopa_reader.ino.bin --notes "..."

--run downloads the "vesopa-reader-firmware" artifact of a "Vesopa Reader - firmware" run (gh).
Writes vesopa_server/firmware/reader/<file>.bin and latest.json (not in git), and prints the
deploy line. Nothing is uploaded here, and no reader changes until someone presses Update (or the
venue has "Update automatically" on for it).

The signing key is Vesopa's, kept out of the repository (it is public):
Documents/Vesopa-Keys/VesopaReaderFirmware, or --key. Losing it means a USB cable for every reader.
"""
import argparse
import base64
import hashlib
import json
import pathlib
import re
import subprocess
import tempfile
import time

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

ROOT = pathlib.Path(__file__).resolve().parents[3]
OUT = ROOT / "vesopa_server" / "firmware" / "reader"
KEY = pathlib.Path.home() / "OneDrive/Documents/Vesopa-Keys/VesopaReaderFirmware/vesopa-reader-firmware-signing.pem"
SLOT = 0x1F0000  # partitions.csv
MARK = re.compile(rb"vesopa-reader-fw:(\d+\.\d+\.\d+)\x00")


def signed_text(version, size, sha256):
    return f"vesopa-reader-fw-v1|{version}|{size}|{sha256}".encode()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--run")
    src.add_argument("--bin", type=pathlib.Path)
    ap.add_argument("--notes", default="")
    ap.add_argument("--key", type=pathlib.Path, default=KEY)
    ap.add_argument("--out", type=pathlib.Path, default=OUT)
    a = ap.parse_args()

    if a.run:
        tmp = tempfile.mkdtemp(prefix="reader-fw-")
        subprocess.run(["gh", "run", "download", a.run, "-R", "Vesopa/Vesopa-Ltd", "-n", "vesopa-reader-firmware", "-D", tmp], check=True)
        a.bin = pathlib.Path(tmp) / "vesopa_reader.ino.bin"
    data = a.bin.read_bytes()
    if data[:1] != b"\xe9":
        raise SystemExit(f"{a.bin} is not an ESP32 program (use vesopa_reader.ino.bin, not the merged file)")
    if len(data) > SLOT:
        raise SystemExit(f"{len(data)} bytes does not fit a slot of {SLOT}")
    versions = {m.decode() for m in MARK.findall(data)}
    if len(versions) != 1:
        raise SystemExit(f"no single firmware version in the file: {sorted(versions)}")
    version = versions.pop()
    sha = hashlib.sha256(data).hexdigest()
    key = serialization.load_pem_private_key(a.key.read_bytes(), None)
    sig = key.sign(signed_text(version, len(data), sha), ec.ECDSA(hashes.SHA256()))

    a.out.mkdir(parents=True, exist_ok=True)
    name = f"vesopa-reader-{version}.bin"
    (a.out / name).write_bytes(data)
    (a.out / "latest.json").write_bytes((json.dumps({
        "version": version, "size": len(data), "sha256": sha, "sig": base64.b64encode(sig).decode(),
        "file": name, "notes": a.notes, "released_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }, indent=1) + "\n").encode())
    print(f"signed {version}: {len(data)} bytes ({len(data) * 100 // SLOT}% of a slot), sha256 {sha}")
    print(f"put it live:  python tool/deploy_backoffice_files.py firmware/reader/{name} firmware/reader/latest.json")


if __name__ == "__main__":
    main()
