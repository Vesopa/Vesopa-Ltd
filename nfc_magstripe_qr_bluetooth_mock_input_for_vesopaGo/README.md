# Vesopa Reader Sim

An Android app that **pretends to be a Vesopa Reader** (the ESP32 + PN532 board
in `vesopa_go/vesopa_reader/`), so Vesopa Go on an iPhone can be tested with
member, gift, gym and staff cards and test payments without the board or the
plastic. Owner, 2026-12-15: "mock that vesopa reader mainly", using **The
Vesopa Kitchen** as the test venue.

Go needs no change: it pairs with the sim from **Cards › Vesopa Reader
Connect › Add a reader** and sends it jobs as it would the board.

## What it does

| Go asks for | The sim answers with |
| --- | --- |
| **Read a card** (any card sheet: staff sign-in, check a member, gift card...) | a pretend **tap** or **swipe** of one of the Kitchen's cards, a real **NFC tap** on the Android, or the card's **QR** for Go's camera |
| **Who is this?** (identify: member, loyalty, staff, enrol) | the card as a tag id; the Vesopa server says who holds it |
| **Test payment** | a pretend bank card: Visa, Mastercard, Google Pay, Apple Pay, Amex, or one that declines |

It also answers **Cancel**, **Time out** and **Read error** from its screen,
can say its NFC board is not answering, and handles a back-office role other
than "till" (check-in, staff clock, kiosk: taps go to the server by themselves).

The **Cards** tab lists the Kitchen's cards from the Vesopa server
(`GET /api/reader/test-cards`, reader token, test venues only:
`vesopa_server/src/reader_test_cards.js`). Numbers can also be typed in.

## Use it

1. Install the APK on the Android (NFC optional). Allow Bluetooth, nearby
   devices and location (Android only names the Wi-Fi with location on).
2. On the iPhone, Vesopa Go signed in to The Vesopa Kitchen: **Cards ›
   Vesopa Reader Connect › Add a reader**. Keep the phones close.
3. Pick **Vesopa Reader**, then any Wi-Fi (the sim uses the Android's own
   connection). Go pairs it, and the Kitchen's cards load on the sim.
4. In Go, open anything that reads a card. The sim shows **Go is asking...**;
   tap, swipe or hold a card.

Both phones on the **same Wi-Fi** is best: jobs then go straight across
(port 8787, encrypted) and a card number of any shape reaches Go. Through the
Vesopa server, a read carries only a tag-shaped id (4, 7 or 10 bytes in hex,
for example an 8-digit staff card); for other numbers the sim sends a steady
7-byte id, or use the QR.

**Forget pairing (BOOT 5 s)** on the Reader tab does what holding the board's
BOOT button does.

## How it is built

The protocol is `vesopa_go/vesopa_reader/README.md`, firmware 0.9.0:

- `lib/sim/ble_setup.dart`: the Bluetooth set-up service (INFO, CONFIG,
  NETWORKS), X25519 + AES-256-GCM, pairing-key proof. Android's advert has no
  room for both the 128-bit service id and the name, so it carries the id.
- `lib/sim/lan_server.dart`: port 8787, `/ping`, sealed `/v1/secure`
  (ping, job, status, cancel), Bonjour `_vesopago._tcp` mode `reader`.
- `lib/sim/cloud_link.dart`: the live link `wss://…/api/reader/ws`, else HTTPS
  hello and long poll.
- `lib/sim/reader.dart`: the reader's state and the job; `cards.dart`: the
  cards; `phone_nfc.dart`: real taps; `reader_crypto.dart`: the reader's side
  of the encryption.

`test/reader_test.dart` runs the sim against copies of Go's own
`reader_ble_crypto.dart` and `reader_lan_crypto.dart` (`test/go/`), plus a whole
Wi-Fi job. Copy them again if Go's change.

```powershell
flutter test
```

**Release** (owner, 2026-12-15: every build goes on go.vesopa.com with a new
version). From the repo root:

```powershell
python nfc_magstripe_qr_bluetooth_mock_input_for_vesopaGo/tool/release.py
```

It raises the version and build number, builds from a short path, keeps
`dist/VesopaReaderSim-<version>-<build>.apk`, publishes it to
`go.vesopa.com/install` (its own section, version shown) and prints the link,
for example `https://go.vesopa.com/install/?readersim=1.0.1`. Then commit
`pubspec.yaml`, `lib/version.dart` and `vesopa_go/web/site/install/index.html`.
`--minor` raises the middle number; `--no-publish` only builds.

On Windows, **build from a short copy** (for example
`robocopy <this folder> E:\work\rsim /MIR /XD build .dart_tool`, then build in
`E:\work\rsim`): this folder's long name pushes the plugins' build paths past
Windows' 260-character limit, and Gradle then fails with "Unable to delete
directory" or "Could not close incremental caches". On the office PC, also set
`JAVA_TOOL_OPTIONS` to a plain temp folder (the Gradle loopback note) and keep
caches on E:. The Android SDK there is 36, so the app asks for Bluetooth
permissions through ble_peripheral rather than permission_handler (which needs 37).

Payments are tests, as on the real reader: no money moves, and only a scheme,
last four and expiry ever leave the sim.
