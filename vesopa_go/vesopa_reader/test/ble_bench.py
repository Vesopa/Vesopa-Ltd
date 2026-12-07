#!/usr/bin/env python3
"""Bench check of the encrypted Bluetooth set-up (firmware 0.5.0), from a
computer next to the reader. Needs: pip install bleak cryptography

    python3 ble_bench.py                       # checks only, changes nothing
    python3 ble_bench.py --wifi "SSID"          # also joins that Wi-Fi, sealed
                                                # (asks for the password, hidden)

The reader must be in set-up (Bluetooth on: not paired, or hold BOOT 5 s).
Watch its serial monitor (115200) for the [reader] lines this expects:
  1. plain wifi  -> "set-up refused: not encrypted"
  2. hello       -> "Bluetooth set-up encrypted" (INFO sec: true)
  3. sealed noop -> "encrypted set-up message: noop"
  4. same again  -> "Bluetooth set-up refused: replayed or not JSON"
  5. bad tag     -> "Bluetooth set-up refused: not sealed for this connection"
"""
import asyncio, base64, getpass, hashlib, hmac, json, os, sys

from bleak import BleakClient, BleakScanner
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

SVC = "6e7a0001-0f6b-4b3e-9a4c-5645534f5041"
INFO = "6e7a0002-0f6b-4b3e-9a4c-5645534f5041"
CONFIG = "6e7a0003-0f6b-4b3e-9a4c-5645534f5041"


async def send(c, msg):
    data = (json.dumps(msg, separators=(",", ":")) + "\n").encode()
    for i in range(0, len(data), 20):
        await c.write_gatt_char(CONFIG, data[i:i + 20], response=True)
    await asyncio.sleep(0.8)


async def info(c):
    return json.loads(bytes(await c.read_gatt_char(INFO)))


async def main(wifi_pass=None):
    dev = await BleakScanner.find_device_by_filter(lambda d, a: SVC in [u.lower() for u in a.service_uuids] or (d.name or "").startswith("Vesopa Reader"), timeout=15)
    if not dev:
        sys.exit("no Vesopa Reader advertising (is it in set-up? hold BOOT 5 s)")
    async with BleakClient(dev) as c:
        await asyncio.sleep(1.5)  # the reader makes its key pair just after the connection
        i = await info(c)
        print("INFO", {k: i.get(k) for k in ("id", "fw", "wifi", "paired", "pk", "sec")})
        assert i.get("pk"), "no pk in INFO: firmware older than 0.5.0?"
        rid, rpk = i["id"], base64.b64decode(i["pk"])
        print("1 plain wifi (must be refused)"); await send(c, {"op": "wifi", "ssid": "bench-plain", "pass": "x"})
        assert (await info(c)).get("ssid") != "bench-plain", "plain wifi was taken"
        g = X25519PrivateKey.generate()
        gpk = g.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
        key = hmac.new(g.exchange(X25519PublicKey.from_public_bytes(rpk)), b"vesopa-reader-ble-v1" + rpk + gpk, hashlib.sha256).digest()
        print("2 hello"); await send(c, {"op": "hello", "pk": base64.b64encode(gpk).decode()})
        assert (await info(c)).get("sec") is True, "reader did not take the hello"
        seq = 0

        def seal(m):
            nonlocal seq
            seq += 1
            n = os.urandom(12)
            ct = AESGCM(key).encrypt(n, json.dumps({**m, "seq": seq}).encode(), f"vesopa-ble:{rid}".encode())
            return {"op": "sealed", "n": base64.b64encode(n).decode(), "c": base64.b64encode(ct).decode()}

        s = seal({"op": "noop"})
        print("3 sealed noop"); await send(c, s)
        print("4 replay"); await send(c, s)
        bad = dict(s, c=base64.b64encode(bytes([base64.b64decode(s["c"])[0] ^ 1]) + base64.b64decode(s["c"])[1:]).decode())
        print("5 changed byte"); await send(c, bad)
        if wifi_pass is not None:
            print("6 sealed wifi"); await send(c, seal({"op": "wifi", "ssid": sys.argv[2], "pass": wifi_pass}))
            for _ in range(30):
                await asyncio.sleep(1)
                w = (await info(c)).get("wifi")
                if w in ("online", "failed"):
                    break
            print("wifi:", w)
        print("done: check the serial log for the lines in this file's header")


if __name__ == "__main__":
    pw = getpass.getpass(f"Wi-Fi password for {sys.argv[2]}: ") if len(sys.argv) == 3 and sys.argv[1] == "--wifi" else None
    asyncio.run(main(pw))
