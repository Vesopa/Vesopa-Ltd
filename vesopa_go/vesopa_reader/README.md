# Vesopa Reader (ESP32 + PN532)

An NFC reader for Vesopa Go: test payments with a bank card, Apple Pay or
Google Pay, and reading member cards and tags. Set up from Vesopa Go over
Bluetooth, then works over Wi-Fi.

**Payments are tests only.** The reader reads the card far enough to show
its scheme, last four digits and expiry, and answers "Approved (test)". No
money moves and nothing goes to a bank: an ESP32 + PN532 is not a certified
payment terminal (EMV L1/L2, PCI PTS), so no payment company takes payments
from it. The whole card number never leaves the reader (`emv.h` keeps it in
memory for the read and wipes it); the server refuses anything that looks
like one.

## Hardware (as built and tested, 2026-12-07)

ESP32 (ESP-32S, 30-pin, ESP32-D0WD-V3) and a PN532 V3 module over I2C.

| PN532 | ESP32 |
| --- | --- |
| VCC | 3V3 |
| GND | GND |
| SDA | D22 (GPIO22) |
| SCL | D21 (GPIO21) |

Buzzer (optional, firmware 0.8.0; off until the back office names a pin):
an **active** 3.3 V buzzer, + to the chosen GPIO (GPIO4 suggested), − to GND.
Pins it may use: 4, 5, 12–19, 23, 25–27, 32, 33 (not 21/22, the PN532; not 2,
the LED; not 0, BOOT).

SDA and SCL are the reverse of the usual ESP32 pins; `PIN_SDA` / `PIN_SCL`
in the sketch match the wiring. PN532 DIP switch for I2C: 1 ON, 2 OFF
(unplug and replug after changing it). The PN532 answers at 0x24.

**Reconnecting (firmware 0.6.0).** The reader always goes back to the last Wi-Fi it was given, and keeps trying it. If it has been off the Wi-Fi for 90 seconds, it restarts with Bluetooth on (0.6.2; Bluetooth cannot be started again within a boot that switched it off, Bluedroid panics), keeping its venue and its pairing, so Vesopa Go can find it: Vesopa Reader Connect > **Reconnect over Bluetooth** gives it a Wi-Fi again, no reset. Once it is back online, Bluetooth goes off before its next call to the server. After a phone has used Bluetooth (or Bluetooth was started again) the reader **restarts** at that point instead (0.6.1): with Bluetooth having run, the ESP32 can no longer check the server's certificate in that boot (every TLS call -1, bench 2026-12-08). Its settings, and a pairing code still waiting, are kept over the restart. A reader paired to a Go device takes set-up over Bluetooth only from that device, which proves it holds the pairing key (below).

Bluetooth is for set-up only: the reader switches it off before its first call to the Vesopa server (firmware 0.2.1), because with Bluetooth running the ESP32 has too little memory left to check the server's certificate ("X509 - Certificate verification failed"; seen on the bench 2026-12-08, the pairing code then failed with -1). To set it up again over Bluetooth, hold BOOT for 5 seconds.

**Set-up readers boot without Bluetooth (firmware 0.9.1).** Starting Bluetooth and then switching it off in the same boot left the memory in pieces: 115 KB free but no block over 19 KB, so every TLS call failed with "SSL - Memory allocation failed" (-1) and the back office showed the reader offline (bench 2026-12-18, VR-68B340). A reader that has a Wi-Fi and a venue now boots with Bluetooth off and its memory freed (largest block 110 KB). Bluetooth still starts on a reader that is not set up, after BOOT is held 5 seconds, and on the restart after 90 s off the Wi-Fi (a mark kept in RTC memory over that restart), so **Reconnect over Bluetooth** still works. When Bluetooth was on and the reader is back online, it restarts without Bluetooth instead of switching it off in that boot. The server task also waits for the clock (NTP, at most 15 s) before its first call: without Bluetooth the first call came while SNTP was looking up its server, and lwIP asserted ("udp_new_ip_type ... Required to lock TCPIP core functionality!") and restarted the reader.

**Press BOOT: Bluetooth for 3 minutes (firmware 0.9.2).** A short press of BOOT (under 2 seconds) restarts a set-up reader with Bluetooth on for 3 minutes, so Vesopa Go can find it and connect (Add a reader, Reconnect over Bluetooth). The Vesopa server waits during the window, because Bluetooth and TLS do not fit in memory together; the reader still answers Go over the Wi-Fi (port 8787). When the window ends, or a phone has finished a set-up, the reader restarts without Bluetooth and goes back to the server. A press while Bluetooth is on adds 3 more minutes. Holding BOOT 5 seconds still forgets the Wi-Fi and the pairing.

The ESP32's blue LED (GPIO2): slow blink, not on Wi-Fi; fast blink, waiting
for a tap; on, card read. Hold **BOOT** for 5 seconds to forget the Wi-Fi
and the pairing.

## Firmware

`firmware/vesopa_reader/`: Arduino sketch. Board `esp32:esp32:esp32` (core
3.3.x), Tools > Partition Scheme > **Custom** (`partitions.csv` in the sketch), library **ArduinoJson** 7.
The workflow "Vesopa Reader - firmware" compiles it on every pull request and
keeps the `.bin` files as a download.

- `pn532.h`: a small PN532 I2C driver (replies up to 255 bytes; the usual
  libraries stop at 64, too short for card records).
- `emv.h`: reads the payment application (PPSE, SELECT, GPO, READ RECORD) for
  scheme, last four, expiry and phone/watch. Tested on a computer:
  `g++ -std=c++17 -Wall -Werror -I firmware/vesopa_reader test/emv_test.cpp -o /tmp/emv_test && /tmp/emv_test`
- `certs.h`: the Let's Encrypt roots the reader checks the Vesopa server
  against.

- `vas.h`: reads a membership card from Apple Wallet. Tested by
  `test/vas_test.cpp` with a recording of a real iPhone.
- `ota_sign.h`: is an update genuine and newer? Tested by `test/ota_test.cpp`.
- `smart_tap.h`: reads a membership card from Google Wallet. Tested by
  `test/smart_tap_test.cpp`.
- `link_tag.h`: the reader as a tag that a phone opens a link from. Tested by
  `test/link_tag_test.cpp`.
- `tag.h`: writes a membership onto an NFC card and reads it. Tested by
  `test/tag_test.cpp`.

## Updates (firmware 0.10.0)

Owner, 2026-12-23: "build the Wi-Fi update with the Update button or update
automatically". A reader is updated over its Wi-Fi from the back office
(Devices > Vesopa Readers > **Update**) or Vesopa Go (Vesopa Reader Connect >
**Update**). **Update automatically** is a switch per reader, off until
someone turns it on: the reader then updates by itself once it has not been
used for ten minutes.

How it goes (`vesopa_server/src/reader_firmware.js`): the server offers the
version (`{"t":"update","version","size","sha256","sig"}` on the live link, or
`update` in the answer to a hello). The reader checks Vesopa's signature, waits
until no card is awaited, closes the live link (only one TLS session fits in
memory), downloads the file into its second program slot, checks its SHA-256
and restarts: about a minute, the blue LED flashing very fast. The new version
is kept once it has reached the Vesopa server. If it crashes, restarts or has
not got there in 5 minutes, the ESP32 starts the old one again, which says so
in its next hello. A download that stopped is tried three times; a version that
was sent back is only tried again when someone presses Update.

**Signing.** Every reader holds Vesopa's public key and installs nothing else.
The private key is Vesopa's, outside this public repository
(Documents/Vesopa-Keys/VesopaReaderFirmware), and the secret
`READER_FIRMWARE_SIGNING_KEY` of the GitHub environment "App Store Connect API",
for the signing workflow. If it is lost, every reader needs a USB cable
again.

**Releasing a version:** raise `FW_VERSION` and merge. The workflow **Vesopa Reader -
release** signs the build from main, keeps it as the GitHub release
`reader-v<version>` and puts it on the server. An older build, or by hand:

    gh workflow run vesopa-reader-release.yml -R Vesopa/Vesopa-Ltd -f build=<run id> -f notes="What is new"

Or on the PC with the key:

    python vesopa_go/vesopa_reader/tool/release_firmware.py --run <run id> --notes "What is new"

and upload the two files it names in admin.vesopa.com > Readers (or put them on the
server with the line it prints). The server checks the signature, as every reader
does, then press **Update** there. A program
may be up to 0x1F0000 bytes (0.10.0 is 95% of that; the workflow stops one that
is bigger).

**By USB, once, for a reader on 0.9.2 or older** (it has one slot). This keeps
its Wi-Fi and pairing, because it leaves 0x9000 to 0xDFFF alone:

    esptool --chip esp32 --baud 460800 write-flash 0x1000 vesopa_reader.ino.bootloader.bin 0x8000 vesopa_reader.ino.partitions.bin 0xe000 boot_app0.bin 0x10000 vesopa_reader.ino.bin

A new board can take `vesopa_reader.ino.merged.bin` at 0x0 instead. On a reader
that is set up, that file wipes the Wi-Fi and the pairing.

## Membership cards in Apple Wallet (firmware 0.11.0)

Owner, 2026-12-23: "a same way to read membership card" as an iPhone shows a
bank card by itself near a reader. While a member's card is awaited (an
identify job for a member, **Read a card** in the back office, the check-in and
kiosk roles) the reader also sends the short frame that asks iPhones for a
pass, so the membership card comes up. It then asks for our pass type
(`vas.h`) and sends the answer on. The answer is encrypted to Vesopa's reader
key: only the server can open it (`vesopa_server/src/reader_apple_pass.js`),
and it finds the member by the card number, as the QR code does. An answer works
once, for three minutes. Nothing changes for bank cards, tags or Android phones,
or for a card read Go does straight over the Wi-Fi.

Server `.env`: `APPLE_WALLET_NFC_READER_KEY` and `APPLE_WALLET_NFC_TYPE`;
without both, readers are never told to ask. `READER_APPLE_PASS_TYPES` adds pass
types for tests: `pass.io.passkit.dev` is PassKit's draft card, which an iPhone
can hold today. It comes up and is read, but it was made with PassKit's key, so
the answer is "made with a different reader key".

Waiting on Apple: a card with tap must be signed with Apple's NFC pass
certificate (case 24212344). Apple's programme also expects certified readers,
which this one is not; ask Apple before using it with members. The protocol is
written from public descriptions, not from Apple's own documents.

## Membership cards in Google Wallet (firmware 0.12.0)

Owner, 2026-12-25: "Google Wallet already showing the Hold near reader ... we
need that read". While a member's card is awaited (as for Apple Wallet above) an
Android phone held on the reader is asked for its Google Wallet card (Smart Tap;
`smart_tap.h`). The phone answers only a reader that signs its random number with
the key uploaded in the Google Pay & Wallet Console, so:

- the key is on the Vesopa server only, never in a reader
  (`vesopa_server/src/reader_smart_tap.js`, the same `.env` keys as Vesopa Go:
  `GOOGLE_SMART_TAP_KEY`, `_KEY_VERSION` 2, `_COLLECTOR_ID` 55414480)
- during the tap the reader asks the server once, over its live link
  (`{"t":"gtap"}`), then finishes with the phone and sends on what it said, still
  encrypted. Without the live link Google Wallet cards are not read
- only the server can open the answer, once, within 15 seconds

Version 1 in the console has no private half anywhere, so no reader can use it:
delete it there. Google certifies Smart Tap readers and this one is not: ask
Google (the support form on the Smart Tap page) before using it with members.
Tested by `test/smart_tap_test.cpp` and `vesopa_server/test/reader-smart-tap.test.js`
against the simulated Wallet phone in `vesopa_go/tool/smarttap`.

## Wallet cards on Vesopa Go's own reads (firmware 0.12.2)

Owner, 2026-12-25: "Put everything necessary to the reader". On an iPad, **Whose card
is it?** (Customers), **Read a card** (Vesopa Reader) and the gift card box ask the
reader directly over the venue's Wi-Fi. Until 0.12.2 such a read never asked a phone for
its membership card, only jobs that came through the server did, so a phone held there
did nothing.

- The reader now asks for Apple Wallet, Google Wallet and written cards there too. Only
  the server can open them, so it asks whose card it is on the live link (`{"t":"whose"}`,
  `ownRead()` in `vesopa_server/src/vesopa_reader.js`) while Vesopa Go waits.
- Vesopa Go gets the member's number, as from their QR code, sealed with the pairing key.
  No app release is needed. It is never in the reader's log. A card of another venue gives
  words, not a number, except at a test venue.
- Without the live link such a read takes plain cards only, as before.

Are the cards themselves right? Actions > **Vesopa Reader - card test**, steps `check`
(`vesopa_server/tool/wallet-tap-check.js`): Google's key, class and cards, and Apple's
certificate. It changes nothing.

## Membership cards written onto an NFC card (firmware 0.12.0)

Owner, 2026-12-25: "writing capabilities for the membership card like Google
Wallet and Apple Wallet ... I have a NFC card there we can write but not
permanently". From admin.vesopa.com > Readers > a reader: find the member, press
**Write to a card**, hold the card on the reader. On NTAG213/215/216 and on MIFARE
Classic with its factory keys (`tag.h`).

- What goes on is `https://go.vesopaepos.com/mc/<22 characters>`: the member's card
  number, encrypted (AES-256; owner, 2026-12-25: "encrypted, similar like Google
  Smart Tap ... it just decrypts and it reads the data"). The key is on the Vesopa
  server only, one for each venue (`seal()` in `vesopa_server/src/reader_tags.js`), so
  the reader passes on what it cannot read, as with a Wallet card. A member with no
  number gets random characters instead, as cards written before did; those still work.
- The server also keeps whom each card was written for, tied to the chip's own id, so a
  copy on another card is refused, and blocking or removing a card works at once. A
  phone that taps the card sees a page that says it is a member card and nothing about
  whose.
- It is not Smart Tap: a plain card always says the same thing, where a phone proves
  itself anew at every tap. It tests all of the way from the card to the member except
  the phone's own part.
- Held loosely, a card of ours used to be taken for a plain one now and then. From
  0.12.3 the reader asks it again, five times, before it believes that.
- Nothing is locked: the card can be written again, or wiped. A card that holds
  something else is left alone unless **Replace what is on it** is ticked.
- Every reader from 0.12.0 on reads them, in every job and role; check-in taps are
  kept offline like any other.
- A chip whose id can be changed can still be copied. For anything worth money use
  NTAG 424 DNA (below).

## Pay by bank (firmware 0.13.0)

Owner, 2026-12-25: "it worked now add to the vesopa reader". **Open Banking's sandbox:
test money only, at a test venue only** (`READER_TEST_OFFICES`). Back office, Devices >
Vesopa Readers > **Pay by bank (test)**: the customer holds an unlocked phone on the
reader, or scans the QR code on that page, and approves at a test bank.

- The page and the payment are openbankingdemo.vesopa.com (`openbanking_demo/`). The Vesopa
  server asks it for a link and asks how it stands (`vesopa_server/src/reader_bank.js`,
  `OPENBANKING_DEMO_KEY` in its `.env`); the reader only gets the link:
  `{"t":"job","kind":"link","url"}`.
- The reader becomes a tag with that link on it (NFC Forum Type 4, read-only;
  `link_tag.h`, and TgInitAsTarget in `pn532.h`), so the phone opens the page by itself.
  It reads no cards meanwhile. It beeps when a phone has read the link.
- The link is taken back as soon as a phone has the page open, on Cancel, and after ten
  minutes. `{"t":"beep","outcome"}` tells the reader the end: one short beep for paid,
  three for not.
- What the reader says of the link is not how the payment went: that comes from the bank
  site only. A reader before 0.13.0, or one that cannot offer the link, leaves the QR code.
- A Cancel that comes after the customer has paid says paid.

**Not yet tried with a real phone.** A phone reads a tag only while it is unlocked, and an
iPhone shows a notice to tap (iPhone XS and newer).

## When a phone is not seen (firmware 0.12.4)

Bench reader, 2026-12-25 and 26: an NFC card was found every time and an iPhone never.

- **The NFC board had frozen**, or was about to: it held its SCL wire down, and only
  taking its power away helped. The reader said nothing but "No card was tapped". Now it
  notices, says "NFC board: it has stopped answering" in its log and "Unplug the reader for
  ten seconds" on Vesopa Go, and looks for the board again every five seconds.
- **It listens harder.** A phone answers more faintly than a card, and the chip starts at
  38 dB of a possible 48 (NXP PN532/C1, tables 221 and 245). While nothing is there the
  reader takes turns between five ways of listening (`EARS` in `pn532.h`) and keeps the
  one that found something.
- **A payment tells iPhones so** (Apple's polling frame, every other look), and it looks
  about three times as often, as short answers are read as short.
- To see what it sees, over USB: `{"op":"hunt"}`. For ten minutes the blue light is on
  while anything is on the reader, and the log says what and at which strength. After the
  board was unplugged and with all of this, a phone was seen 15 times in 14 minutes. Which
  of these made the difference is not known.

Hold a phone a little above the reader and lower it: its metal can put out the small
antenna when it is pressed flat.

## Cancel (firmware 0.12.1, Vesopa Go's next version)

Owner, 2026-12-25: "sometimes the cancel button is not working". Whoever presses
Cancel has their answer at once; the reader is told until it has heard:
- Vesopa Go said it once over the Wi-Fi and lost it when the reader was busy; now it
  says it again, and a new job waits for the reader to let go.
- The server ends the job itself, tells the reader down the live link and at every
  hello until it answers, and holds the next job back until then (2.5 s at most).
- The reader answers the Wi-Fi from a task of its own, and its Wi-Fi no longer dozes
  between packets, so it hears a Cancel while it is reading a card; what was cancelled
  stays cancelled. Bench, a request every 60 ms for a minute: 0.12.0 lost 5 of 265 and
  took up to 0.9 s with a card on it; 0.12.1 lost none of 904, at most 23 ms with a card.

An update whose connection breaks off goes on from where it stopped (0.12.1), up to
fifteen times: 300 ms from the server the file takes about three minutes.

## Which version, and when

admin.vesopa.com > Readers (`vesopa_server/src/reader_policy.js`): one choice for
every registered reader (the newest as it is released, up to a named version, or
only when somebody presses Update) and the **working hours**. A reader updates by
itself only outside them, by its own venue's clock, once it has been unused for ten
minutes. Nothing updates by itself until that is saved once. A reader never goes back
to an older version, except by itself when a new one does not reach the server.

## Every reader on admin.vesopa.com

**Readers** lists every reader that has ever reached the server. Register each one
once: it is known by its chip, so it stays registered whatever happens to it. Its
page shows its keys (public halves), what it read, its hardware and its live log,
and updates it over the Wi-Fi. At a test venue (`READER_TEST_OFFICES`) a reader also
reads the cards of every other Vesopa venue, and says which venue they belong to.

## Live log and set-up over USB

Plug the reader into a computer and open the serial monitor at **115200**
baud (Arduino IDE: Tools > Serial Monitor; or
`arduino-cli monitor -p /dev/cu.usbserial-XXXX -c baudrate=115200`). Every
line starts `[reader]`. Type one line of JSON and press Enter:

- `{"op":"wifi","ssid":"Venue Wi-Fi","pass":"..."}` joins a Wi-Fi network
  (the password is never logged)
- `{"op":"claim","code":"123456"}` joins a venue: the code comes from the back
  office, **Devices > Vesopa Readers > Add a reader** (15 minutes, once)
- `{"op":"info"}` prints the reader's state

Once joined, the same log shows live in the back office, **Devices > Vesopa
Readers**, with **Read a card** and **Test payment** (no money taken).

## Encryption on the Wi-Fi (firmware 0.4.0, Vesopa Go 1.2.80)

Go and its reader talk straight to each other on port 8787, and every request
and answer there is sealed with AES-256-GCM (owner, 2026-12-08: "must use the
secure layer and encryption for card transactions"):

- key: HMAC-SHA256(pairing key, `vesopa-reader-lan-v1`), never sent. The
  pairing key no longer crosses the Wi-Fi either (it used to go as a Bearer
  header).
- `POST /v1/secure` with `{"n": base64 nonce, "c": base64 ciphertext+tag}`;
  inside, `{"op": "ping" | "job" | "status" | "cancel", "ts": Unix ms, ...}`.
- request aad `vesopa-req:<reader id>`; answer aad
  `vesopa-res:<reader id>:<request n>`, so an answer fits one request only.
- the reader refuses a request it cannot open, one it has seen (the last 32
  nonces), and one more than two minutes off once it has the time.
- the plain `/job` routes answer 426, so an older Go goes through the Vesopa
  server (TLS) instead; `/ping` stays plain (no card data) and says
  `"secure": 1`.

`lan_crypto.h` is the reader's side, `lib/reader/reader_lan_crypto.dart` Go's.
Checked on the bench reader (2026-12-08) with Go's own crypto file: sealed
ping, job, status and cancel work; plain `/job` 426; another key, a replayed
request and a changed byte 401; a request 10 minutes old 400; a sealed round
trip 24 to 32 ms.

## Encryption over Bluetooth (firmware 0.5.0, Vesopa Go 1.2.81)

The Wi-Fi password and the pairing key used to cross Bluetooth as plain JSON.
Now each Bluetooth connection gets its own key:

- the reader makes a new X25519 key pair when a phone connects and puts the
  public key in INFO as `pk`;
- Go sends `{"op":"hello","pk": <its X25519 public key>}`; both make
  key = HMAC-SHA256(shared secret, `vesopa-reader-ble-v1` | reader pk | Go pk),
  and INFO says `"sec": true`;
- every secret then goes as `{"op":"sealed","n":..,"c":..}`, AES-256-GCM,
  aad `vesopa-ble:<reader id>`, inside the usual message plus `"seq"` (1, 2,
  3, ...): a changed byte, another reader, or a `seq` that does not go up is
  refused. The key is wiped when the phone lets go or Bluetooth goes off.
- a reader already paired to a Go device (0.6.0) wants, inside, `"proof"` =
  base64 HMAC-SHA256(pairing key, `vesopa-reader-ble-auth` | reader pk | Go
  pk): the key is proved, never sent, and the proof fits one connection only,
  so for a paired reader even someone relaying between phone and reader
  cannot use it.

Someone listening to the Bluetooth sees only the two public keys. The reader
has no screen to compare a code on, so like Bluetooth's own "Just Works"
pairing this does not stop an active attacker sitting between the phone and
the reader during the minute of set-up. `ble_crypto.h` is the reader's side,
`lib/reader/reader_ble_crypto.dart` Go's (tested against values made with
Python's `cryptography`), and `test/ble_bench.py` checks a real reader.
The USB serial set-up stays as it is (someone with the reader in their hands).

## Reader modes (firmware 0.7.0: membership, loyalty, staff, till)

Owner, 2026-12-08. The reader never takes real money (an ESP32 + PN532 is
not a certified terminal): "act as terminal" means it runs the checkout
steps around a certified payment (who the member is, points, staff
approval). It only reports **what** was tapped; the server decides **who**
(`vesopa_server/src/reader_credentials.js`). The full card number never
leaves the reader.

**Identify job** (phase 1): `{kind: "identify", purpose:
member|loyalty|staff|enrol|any, prompt?}` (through Vesopa only: the live
link or the HTTPS poll). The answer:

    {"status":"read","credential":{"type":"uid|sun|phone","value":"...","tech":"ntag213|ntag215|ntag216|ntag|ultralight|classic|isodep|phone"}}

- `uid`: a tag's or plain card's id. NTAG21x is told apart by GET_VERSION
  (InCommunicateThru). Easy to copy: for earning and check-in.
- `phone`: a phone or watch (4-byte random id starting 0x08, new every
  tap). Never names anyone; the member QR in the app is the way.
- `sun` (phase 5): an NTAG 424 DNA's SUN record, passed on unchanged and
  checked by the server (CMAC and counter).

The server keeps only HMAC-SHA256(type:value) under a random per-venue key
(`bo_reader_credentials`), with one holder (a member: `epos_customers.id`;
or staff, phase 3) and a status (active, blocked, lost), checked on every
tap so a block works on every reader at once. Taps are logged in
`bo_reader_taps`. The value never goes back out: Go and the back office see
`{credential: {type, tech}, outcome: ok|refused|unknown, holder?}`.

- Link: back office Customers › a member › Cards › Link a card, or Go's
  Member sheet › Tap member card › (not linked) find the member › Link the
  tapped card. Linked to someone else: "Move it here?". Phones refused.
- Routes: `POST /api/{go,backoffice}/readers/:id/jobs/:job/link`,
  `GET /api/{go,backoffice}/credentials?holder_kind=&holder_id=`,
  `POST …/credentials/:ref/status`, `DELETE /api/backoffice/credentials/:ref`,
  `GET /api/backoffice/credentials/:ref/taps`.
- A reader before 0.7.0 answers an identify job as a plain read; the
  server takes its tag id as a `uid` credential.

**Loyalty (phase 2):**
- Earn: Go now credits a member's points once the bill is paid (`POST
  /api/loyalty/points` kind `earn` with the order id; before, Go filed
  `points_earned` on the sale and never credited it). One earn per sale:
  the server answers 409 `already_earned` to a second.
- No member on the sale: the Paid screen shows "Tap a loyalty card to earn
  points" for 30 s (an identify job, purpose `loyalty`).
- Redeem: a member with a card linked taps it before their points are
  spent (Loyalty points dialog). No reader, or no card: as before.
- Balance: Member sheet › Tap member card shows it.
- Stamps: Loyalty › Earning › Earn by "Stamps: one per paid visit"
  (`earn_mode`, `stamps_per_visit`). A stamp is a point, so the minimum to
  redeem is the stamps for a reward and the point value makes up the reward.

**Staff (phase 3):** a staff card is a card linked under Staff › a person
› Cards (back office), or the staff card the tills already keep
(`bo_clarks.swipe_card`, matched by the server for purpose `staff`/`any`).
An identify job stays `resolving` until the server knows whose it is.
- Sign in: Go's lock screen › Staff card on the reader.
- Clock in or out: Go's lock screen › Clock in or out (`POST
  …/jobs/:job/clock`; the open shift decides, as `/till/clock`; one use per
  tap). Timesheets as before (corrections stamped `adjusted_by`).
- Manager approval: void and refund in Go take a manager's PIN, or with it
  left empty "Manager approval: tap card" (`POST …/jobs/:job/approve`): the
  server checks the approver's permission group (the key, or Is manager; no
  group = every key) and logs it in `bo_reader_audit`, as PIN approvals are
  (`POST /api/go/audit`). Back office: Devices › Card readers › Approvals.

**Always-on roles (phase 4, firmware 0.8.0, `src/reader_roles.js`):** a
back-office setting per reader (Devices › Card readers › a reader › Role,
Buzzer). **Till** is the default and changes nothing: the reader waits for
jobs from Go. The others listen all the time, between Go's jobs:
- **Check-in**: a member's linked card checks them in at the door
  (`bo_reader_checkins`; `GET /api/backoffice/reader-checkins`).
- **Staff clock**: a staff card (linked, or the tills' swipe card) clocks
  in or out, as Go's lock screen does (`epos_time_clock`, terminal
  `reader:<id>`).
- **Kiosk**: says whether a card is known (member or staff).
- Link frames: the server sends `{"t":"config","role","buzzer"}` after a
  hello carrying `"roles":1` (0.8.0; older readers get nothing new) and at
  once when the back office changes it. Each tap goes up as `{"t":"tap",
  "id","credential","ts"}` (the same card again within 3 s is one tap); the
  answer is `{"t":"tap_result","id","outcome":"ok|refused|unknown",
  "message"}`. A tap id seen before is answered without acting again.
- Beeps (and the blue LED with them): one short, ok; three, refused; one
  long, unknown.
- Offline: check-in and clock taps the server could not answer within 4 s
  are kept, up to 200, in NVS (kept over a restart), and sent oldest first
  with `"queued":true` and the time they were made, so a shift starts when
  the card was tapped. The reader gives one short beep for a kept tap (it
  cannot yet know the answer). A kept tap older than 7 days is refused; a
  kept clock-out from before the open shift began is left out. A kiosk tap
  with no answer gets the long beep. Changing the role lets go of kept
  taps.

**Secure tags, NTAG 424 DNA `sun` (phase 5, firmware 0.9.0,
`src/reader_sun.js`):** behind a setting, back office Devices › Card
readers › Secure tags (the tags' SDM meta-read and file-read keys, 32 hex
each; kept encrypted under the server secret, never shown again).
- The reader reads the tag's NDEF URL (SELECT D2760000850101, file E104) and
  sends `{"type":"sun","value":<the URL>,"uid":<plain id>}`; an always-on
  reader keeps just the two parts, `"<PICC data>:<CMAC>"` (48 bytes a kept
  tap).
- The server decrypts the PICC data (AES-128, meta key: tag 0xC7, the id, a
  3-byte counter), derives the session key (CMAC over `3CC3 0001 0080` + id
  + counter, file key) and checks the 8-byte SDMMAC over nothing
  (SDMMACInputOffset = SDMMACOffset, as NXP's example tags) or over the URL
  from the PICC data to the CMAC. Checked against NXP's published example
  (UID 04DE5F1EACC040, counter 61) and RFC 4493.
- The counter must go up: the same or a lower one is refused
  (`replayed`), so a copied URL works at most once, never after the real
  tag. Counters per tag in `bo_reader_sun_counters` (by hash, not the id).
- A card linked from a checked tap (type `sun`) is refused when only its
  plain id is shown (`needs_sun`): a clone of the id is not enough.
- Without keys, nothing changes: the tag counts by its plain id, as in
  phases 1–4.
- Tags must be set up (personalised) with SDM by the venue's tag supplier
  or NXP's TagXplorer; the reader does not write keys to tags.

**Charge screen (phase 6):**
- Card machine only where it can work. Go sends a payment to a Stripe
  reader from the server (`process_payment_intent`, Stripe's
  "server-driven" integration), which only the WisePOS E, S700/S710 and
  the sandbox's simulated reader take. Others (an M2, a phone's Tap to Pay)
  answered "This device type does not support the server-driven
  integration mode" (the owner's £0.60 test, 2026-12-08).
  - The server marks each reader `server_driven` and refuses the rest
    (409 `not_server_driven`) before any payment exists.
  - Go never picks one, greys it out under Card reader, and hides the
    Card machine key when the venue has none. From Go 1.2.84 the main
    Card key is never the card machine either, even on a device set to
    "Card machine" (the owner's £0.66, 2026-12-08: the setting sent it to
    an M2); it is Tap to Pay where the device has it. With no reader Go
    can drive and no Tap to Pay, Card says so at once, before anything is
    sent.
- The reader's own payments are **Training payments** (no money): the
  ESP32 + PN532 is not a certified terminal. The charge goes through Tap to
  Pay, a supported Stripe machine, QR Pay or cash. From Go 1.2.84 the charge
  screen has a **Vesopa Reader Training** key (last, as in the spec) when
  a reader is paired: a training payment of the amount on the pad; no money
  is taken and the bill stays open.
- **Sell in Stripe test mode (Go 1.2.84; owner, 2026-12-08: "it's a test
  card payment and it should work also"):** on a venue whose Stripe is the
  sandbox, with no reader Go can drive and a Vesopa Reader paired, Card (or
  the "Vesopa Reader (test)" key) takes the sale on the Vesopa Reader. The
  server runs it again in Stripe's sandbox (`reader_stripe_test.js`), and
  once Stripe says succeeded the bill closes with a card tender whose
  reference is `test:pi_…` (never treated as real money). In live mode it
  is refused with a clear message: the reader is not a certified terminal.

## How it talks

1. **Bluetooth set-up** (service `6e7a0001-0f6b-4b3e-9a4c-5645534f5041`,
   advertised as "Vesopa Reader XXXX"): `INFO` (…0002, read/notify, JSON
   state), `CONFIG` (…0003, write, JSON lines ending `\n`, in chunks:
   `{"op":"scan"}`, `{"op":"wifi","ssid","pass"}`,
   `{"op":"pair","token","lkey","name","server"}`, `{"op":"forget"}`),
   `NETWORKS` (…0004, read, Wi-Fi networks seen). Once paired, every op but
   `scan` needs proof of the pairing key, so only its own Go device can
   change it (0.6.0: `"proof"` inside the sealed message, below; before,
   the key itself as `"auth"`).
   From firmware 0.5.0 the secrets (`wifi`, `pair`, `forget`) go only
   **encrypted**: see below. Sent in the clear they are refused.
2. **Venue Wi-Fi** (first choice): announced by Bonjour as `_vesopago._tcp`
   with TXT `id`, `name`, `mode=reader`; a small server on port 8787:
   `GET /ping`, and with `Authorization: Bearer <pairing key>`:
   `POST /job` `{id, kind: pay|read, amount_minor, currency}`,
   `GET /job?id=`, `POST /job/cancel?id=`.
3. **Vesopa server** (when the local way does not answer): the reader says
   hello and waits for jobs at `/api/reader/*` with its own token
   (`vesopa_server/src/vesopa_reader.js`).

   **Live link (firmware 0.3.0):** once it holds a token, the reader keeps one
   `wss://` connection open to `/api/reader/ws` (token in the upgrade's
   `Authorization` header, the server checked against `certs.h` like every
   other call). The server pushes `{t:job}` and `{t:cancel}` the moment they
   exist; `{t:hello}`, `{t:log}` and `{t:result}` go up the same connection,
   with no new TLS handshake per message (1 to 2 s each on the ESP32).
   Measured on the bench (2026-12-08, reader on Wi-Fi): a job reached the
   reader and it said so in 45 to 246 ms, a cancel came back as a result in
   39 to 82 ms. While the link is down, or on a server without it, the reader
   falls back to the HTTPS long-poll above by itself. `ws_link.h` is the
   client (RFC 6455: masked frames, ping/pong, close, `Sec-WebSocket-Accept`
   checked).

   Card data on it: only the scheme, last four, expiry and phone/watch, as
   before; a read from a phone or watch says `phone: true` (its id is random
   on every tap).
