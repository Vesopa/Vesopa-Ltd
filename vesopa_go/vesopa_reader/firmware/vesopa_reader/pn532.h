// A small PN532 driver over I2C: just what the Vesopa Reader needs (find a
// card, exchange APDUs with it, let it go). Written here rather than taken
// from a library because the libraries cap a reply at 64 bytes, and an EMV
// card's records are longer than that.
//
// Wiring as built (vesopa_go/vesopa_reader/README.md): PN532 V3, DIP switch
// 1 ON 2 OFF (I2C), SDA on GPIO22, SCL on GPIO21, address 0x24.
#pragma once

#include <Arduino.h>
#include <Wire.h>

#include "vas.h"

namespace pn532 {

constexpr uint8_t ADDR = 0x24;
constexpr size_t MAXFRAME = 276;  // the longest reply: 265 bytes of data in an extended frame

static uint8_t buf[MAXFRAME + 8];

inline bool waitReady(uint32_t ms) {
  const uint32_t until = millis() + ms;
  while ((int32_t)(until - millis()) > 0) {
    if (Wire.requestFrom((uint16_t)ADDR, (size_t)1) == 1 && (Wire.read() & 0x01)) return true;
    delay(2);
  }
  return false;
}

// Reads `n` bytes after the ready byte into buf.
inline bool readRaw(size_t n) {
  if (n > sizeof(buf)) return false;
  if (Wire.requestFrom((uint16_t)ADDR, (size_t)(n + 1)) != n + 1) return false;
  if (!(Wire.read() & 0x01)) return false;
  for (size_t i = 0; i < n; i++) buf[i] = Wire.read();
  return true;
}

inline bool sendCommand(const uint8_t *cmd, size_t len) {
  // 00 00 FF LEN LCS D4 cmd... DCS 00
  const uint8_t l = (uint8_t)(len + 1);
  uint8_t sum = 0xD4;
  Wire.beginTransmission(ADDR);
  Wire.write((uint8_t)0x00); Wire.write((uint8_t)0x00); Wire.write((uint8_t)0xFF);
  Wire.write(l); Wire.write((uint8_t)(0x100 - l));
  Wire.write((uint8_t)0xD4);
  for (size_t i = 0; i < len; i++) { Wire.write(cmd[i]); sum += cmd[i]; }
  Wire.write((uint8_t)(0x100 - sum)); Wire.write((uint8_t)0x00);
  if (Wire.endTransmission() != 0) return false;
  // ACK: 00 00 FF 00 FF 00
  if (!waitReady(50) || !readRaw(6)) return false;
  return buf[0] == 0x00 && buf[1] == 0x00 && buf[2] == 0xFF && buf[3] == 0x00 && buf[4] == 0xFF;
}

// The reply to the last command: its data (after D5 and the command code)
// into `out`, its length returned; -1 on no reply or a bad frame.
inline int readReply(uint8_t command, uint8_t *out, size_t cap, uint32_t ms) {
  if (!waitReady(ms)) return -1;
  // Only as much as the answer can be (0.12.4): the longest one takes 25 ms on the bus, and a search for a
  // card asks for a short one again and again.
  const size_t room = cap + 14 < MAXFRAME ? cap + 14 : MAXFRAME;
  if (!readRaw(room)) return -1;
  // Skip any leading zeros before 00 FF.
  size_t i = 0;
  while (i + 1 < room && !(buf[i] == 0x00 && buf[i + 1] == 0xFF)) i++;
  if (i + 4 >= room) return -1;
  size_t len = buf[i + 2], at = i + 4;
  if (len == 0xFF && buf[i + 3] == 0xFF) {
    // An extended frame, for more than 255 bytes (0.12.0: a Google Wallet card's answer can be this long).
    if (i + 7 >= room) return -1;
    len = (size_t)buf[i + 4] << 8 | buf[i + 5];
    if ((uint8_t)(buf[i + 4] + buf[i + 5] + buf[i + 6]) != 0) return -1;
    at = i + 7;
  } else if ((uint8_t)(len + buf[i + 3]) != 0) {
    return -1;
  }
  if (len < 2 || at + len + 1 > room) return -1;
  const uint8_t *p = buf + at;
  uint8_t sum = 0;
  for (size_t j = 0; j <= len; j++) sum += p[j];  // the data and its checksum
  if (sum != 0) return -1;
  if (p[0] != 0xD5 || p[1] != (uint8_t)(command + 1)) return -1;
  const size_t n = len - 2;
  if (n > cap) return -1;
  memcpy(out, p + 2, n);
  return (int)n;
}

// Questions in a row the chip did not even take. It takes every one, card or no card, so a run of these
// means it has frozen, or lost its power (0.12.4; seen on the bench, 2026-12-26).
static uint16_t deaf = 0;
inline int call(const uint8_t *cmd, size_t len, uint8_t *out, size_t cap, uint32_t ms = 1000) {
  if (!sendCommand(cmd, len)) { if (deaf < 1000) deaf++; return -1; }
  deaf = 0;
  return readReply(cmd[0], out, cap, ms);
}

// Firmware version (IC, Ver, Rev, Support), 0 when the PN532 does not answer.
inline uint32_t firmware() {
  const uint8_t cmd[] = {0x02};
  uint8_t r[4];
  return call(cmd, sizeof(cmd), r, sizeof(r)) == 4 ? ((uint32_t)r[0] << 24 | (uint32_t)r[1] << 16 | (uint32_t)r[2] << 8 | r[3]) : 0;
}

// The two wires to the chip, before anything is said on them (0.12.4). A chip that was cut off in the
// middle of an answer (the reader restarted) holds SDA down for ever: up to 20 clocks let it finish. Says
// what the wires do: "" as they should, or what is wrong.
inline const char *freeBus(int sda, int scl) {
  pinMode(sda, INPUT_PULLUP);
  pinMode(scl, INPUT_PULLUP);
  delay(2);
  if (!digitalRead(scl)) return "SCL is held down";
  if (digitalRead(sda)) return "";
  pinMode(scl, OUTPUT_OPEN_DRAIN);
  for (int i = 0; i < 20 && !digitalRead(sda); i++) {
    digitalWrite(scl, LOW);
    delayMicroseconds(10);
    digitalWrite(scl, HIGH);
    delayMicroseconds(10);
  }
  // A stop: SDA goes up while SCL is up.
  pinMode(sda, OUTPUT_OPEN_DRAIN);
  digitalWrite(sda, LOW);
  delayMicroseconds(10);
  digitalWrite(sda, HIGH);
  delayMicroseconds(10);
  pinMode(sda, INPUT_PULLUP);
  delay(1);
  return digitalRead(sda) ? "SDA was held down, now free" : "SDA is held down";
}

// Does anything at all answer at the chip's address? Not even that, with both wires up: it has no power, or
// a wire is off.
inline bool there() {
  for (int i = 0; i < 5; i++) {
    Wire.beginTransmission(ADDR);
    if (Wire.endTransmission() == 0) return true;
    delay(10);
  }
  return false;
}

inline bool begin(int sda, int scl) {
  Wire.end();
  const char *bus = freeBus(sda, scl);
  if (*bus) Serial.printf("[reader] NFC board: %s\n", bus);
  Wire.setBufferSize(MAXFRAME + 8);
  Wire.begin(sda, scl, 100000);
  // Wake it: the PN532 sleeps until it hears something on the bus.
  Wire.beginTransmission(ADDR);
  Wire.endTransmission();
  delay(20);
  if (!firmware()) return false;
  uint8_t r[4];
  const uint8_t sam[] = {0x14, 0x01, 0x14, 0x01};  // normal mode, IRQ on
  if (call(sam, sizeof(sam), r, sizeof(r)) < 0) return false;
  // Try a card for a moment and come back (MxRtyPassiveActivation), so the
  // loop keeps serving the Wi-Fi while it waits for a tap.
  const uint8_t retries[] = {0x32, 0x05, 0xFF, 0x01, 0x05};
  return call(retries, sizeof(retries), r, sizeof(r)) >= 0;
}

struct Target {
  uint8_t uid[10];
  uint8_t uidLen = 0;
  uint8_t sak = 0;
  bool isoDep() const { return sak & 0x20; }  // speaks ISO 14443-4: a bank card or a phone
};

// One go at finding a Type A card or phone in the field.
inline bool find(Target &t) {
  const uint8_t cmd[] = {0x4A, 0x01, 0x00};
  uint8_t r[64];
  const int n = call(cmd, sizeof(cmd), r, sizeof(r), 400);
  // NbTg, Tg, SENS_RES(2), SEL_RES, NFCIDLength, NFCID...
  if (n < 6 || r[0] != 1) return false;
  t.sak = r[4];
  t.uidLen = r[5] > sizeof(t.uid) ? sizeof(t.uid) : r[5];
  if (n < 6 + t.uidLen) return false;
  memcpy(t.uid, r + 6, t.uidLen);
  return true;
}

// An APDU to the card found; the reply (with SW1 SW2) into out. -1 on failure.
inline int apdu(const uint8_t *c, size_t len, uint8_t *out, size_t cap) {
  if (len > 250) return -1;
  uint8_t cmd[256];
  cmd[0] = 0x40;  // InDataExchange
  cmd[1] = 0x01;  // target 1
  memcpy(cmd + 2, c, len);
  static uint8_t r[MAXFRAME];
  int n = call(cmd, len + 2, r, sizeof(r), 1500);
  size_t got = 0;
  for (;;) {
    if (n < 1 || (r[0] & 0x3F) != 0) return -1;
    if (got + (size_t)(n - 1) > cap) return -1;
    memcpy(out + got, r + 1, n - 1);
    got += (size_t)(n - 1);
    if (!(r[0] & 0x40)) return (int)got;
    n = call(cmd, 2, r, sizeof(r), 1500);  // the chip holds more of the same answer
  }
}

// How hard the chip listens (0.12.4). A phone answers more faintly than a card, and the chip starts at
// 38 dB of a possible 48 (NXP PN532/C1, table 245), leaving out answers below level 8 of 15 (table 221).
// The other values are the chip's own (UM0701-02, table 19); it already sends at full strength.
struct Ear { uint8_t gain, level, db; };
static const Ear EARS[] = {{5, 8, 38}, {7, 8, 48}, {6, 8, 43}, {7, 5, 48}, {6, 5, 43}};
static const size_t EAR_COUNT = sizeof(EARS) / sizeof(*EARS);
inline bool listen(const Ear &e) {
  const uint8_t cmd[] = {0x32, 0x0A, (uint8_t)(0x09 | e.gain << 4), 0xF4, 0x3F, 0x11, 0x4D, (uint8_t)(e.level << 4 | 0x05), 0x61, 0x6F, 0x26, 0x62, 0x87};
  uint8_t r[4];
  return call(cmd, sizeof(cmd), r, sizeof(r), 100) >= 0;
}

// The field off for a moment: a phone held on the reader takes it for a new tap.
inline void fieldReset() {
  uint8_t r[4];
  const uint8_t off[] = {0x32, 0x01, 0x00}, on[] = {0x32, 0x01, 0x01};
  call(off, sizeof(off), r, sizeof(r), 100);
  delay(40);
  call(on, sizeof(on), r, sizeof(r), 100);
}

// A raw frame to a tag that is not ISO 14443-4 (NTAG, Ultralight): InCommunicateThru. -1 on failure.
inline int thru(const uint8_t *c, size_t len, uint8_t *out, size_t cap) {
  if (len > 60) return -1;
  uint8_t cmd[64];
  cmd[0] = 0x42;
  memcpy(cmd + 1, c, len);
  uint8_t r[64];
  const int n = call(cmd, len + 1, r, sizeof(r), 300);
  if (n < 1 || (r[0] & 0x3F) != 0) return -1;
  if ((size_t)(n - 1) > cap) return -1;
  memcpy(out, r + 1, n - 1);
  return n - 1;
}

// How long InCommunicateThru waits for an answer: 100 us x 2^(n-1). The chip starts at 0x0A (51 ms).
inline void thruTimeout(uint8_t n) {
  const uint8_t cmd[] = {0x32, 0x02, 0x00, 0x0B, n};
  uint8_t r[4];
  call(cmd, sizeof(cmd), r, sizeof(r), 100);
}

// How often find() asks before it gives up (0: once, so announce() comes round quickly).
inline void findRetries(uint8_t n) {
  const uint8_t cmd[] = {0x32, 0x05, 0xFF, 0x01, n};
  uint8_t r[4];
  call(cmd, sizeof(cmd), r, sizeof(r), 100);
}

// Tells an iPhone nearby what this reader reads (Apple's "enhanced contactless polling", version 1), so it
// brings up the right card: passes only, so the membership card; or a payment (0.12.4), so the bank card.
// Right after a find() that found nothing: the field is on and the chip is set for type A. Nothing
// answers it.
enum Wanted : uint8_t { PASS_OR_PAYMENT = 0x00, PASSES = 0x02, PAYMENT = 0x03 };
inline void announce(Wanted what = PASSES) {
  const uint8_t bits[] = {0x08, 0x63, 0x3D, 0x00};  // WriteRegister BitFraming: whole bytes (find() leaves 7 bits)
  uint8_t r[4];
  if (call(bits, sizeof(bits), r, sizeof(r), 100) < 0) return;
  uint8_t frame[7] = {0x6A, 0x01, 0x00, 0x00, what};
  const uint16_t crc = vas::crcA(frame, 5);
  frame[5] = (uint8_t)crc;
  frame[6] = (uint8_t)(crc >> 8);
  uint8_t none[4];
  thru(frame, sizeof(frame), none, sizeof(none));
}

inline void release() {
  const uint8_t cmd[] = {0x52, 0x00};
  uint8_t r[2];
  call(cmd, sizeof(cmd), r, sizeof(r), 200);
}

// ---- The chip as a tag (0.13.0, link_tag.h): a phone reads the reader ----------------------------

// Starts waiting for a phone and comes straight back; tagHeld() says when one is there. Its own field is
// off meanwhile, so nothing else can be read.
inline bool tagWait() {
  uint8_t r[4];
  const uint8_t off[] = {0x32, 0x01, 0x00};
  const uint8_t as[] = {0x12, 0x34};  // SetParameters: as after power-up (0x14), and an ISO 14443-4 card
  if (call(off, sizeof(off), r, sizeof(r), 100) < 0 || call(as, sizeof(as), r, sizeof(r), 100) < 0) return false;
  // TgInitAsTarget: passive, ISO 14443-4 only; ATQA 0004, id 08 + three bytes, SAK 20. No FeliCa, no
  // general or historical bytes.
  uint8_t cmd[38] = {0x8C, 0x05, 0x04, 0x00, 0x56, 0x53, 0x50, 0x20};
  if (sendCommand(cmd, sizeof(cmd))) { deaf = 0; return true; }
  if (deaf < 1000) deaf++;
  return false;
}
inline bool tagHeld(uint32_t ms) {
  if (!waitReady(ms)) return false;
  static uint8_t r[MAXFRAME];
  return readReply(0x8C, r, sizeof(r), 20) >= 1;
}
// One command from the phone; -1 when it has gone or says nothing for `ms`.
inline int tagGet(uint8_t *out, size_t cap, uint32_t ms) {
  const uint8_t cmd[] = {0x86};
  static uint8_t r[MAXFRAME];
  const int n = call(cmd, sizeof(cmd), r, sizeof(r), ms);
  if (n < 1 || (r[0] & 0x3F) != 0 || (size_t)(n - 1) > cap) return -1;
  memcpy(out, r + 1, n - 1);
  return n - 1;
}
inline bool tagPut(const uint8_t *data, size_t len) {
  if (len > 200) return false;
  uint8_t cmd[201] = {0x8E}, r[2];
  memcpy(cmd + 1, data, len);
  return call(cmd, len + 1, r, sizeof(r), 500) >= 1 && (r[0] & 0x3F) == 0;
}
// Stops waiting (an ACK from this side ends whatever the chip is doing) and makes it a reader again.
inline void tagEnd() {
  static const uint8_t ack[] = {0x00, 0x00, 0xFF, 0x00, 0xFF, 0x00};
  Wire.beginTransmission(ADDR);
  Wire.write(ack, sizeof(ack));
  Wire.endTransmission();
  delay(5);
  const uint8_t as[] = {0x12, 0x14};
  uint8_t r[4];
  if (call(as, sizeof(as), r, sizeof(r), 100) < 0) call(as, sizeof(as), r, sizeof(r), 100);
}

}  // namespace pn532
