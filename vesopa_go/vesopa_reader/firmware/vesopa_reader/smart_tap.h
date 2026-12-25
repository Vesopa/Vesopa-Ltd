// Membership and loyalty cards in Google Wallet, by holding an Android phone near the reader (0.12.0;
// owner, 2026-12-25: "Google Wallet already showing the Hold near reader ... we need that read").
//
// Google calls it Smart Tap. The phone answers only a reader that signs the phone's own random number
// with Vesopa's key. That key opens every venue's cards, so it is not in here: the Vesopa server signs
// while the phone is held on the reader (vesopa_server/src/reader_smart_tap.js) and opens the answer.
// This reader carries messages between the two:
//   1. SELECT SMART TAP: the phone's random number
//   2. ask the server (over the live link): two commands, ready to send
//   3. NEGOTIATE, then GET DATA with the next sequence number, and GET MORE DATA while there is more
//   4. all of it goes to the server, which alone can read it
//
// The same protocol as Vesopa Go on Android (SmartTapSession.java), from Google's Apache-2.0 sample
// terminal. Only the C library here, so test/smart_tap_test.cpp runs it on a computer.
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace gtap {

typedef int (*Apdu)(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap);

struct Commands {
  uint8_t neg[264];
  size_t negLen = 0;
  uint8_t get[264];
  size_t getLen = 0;
  size_t seq = 0;  // where the sequence number goes in get
};

// Asks the server for the commands for this phone. False: it said no, or did not answer in time.
typedef bool (*Ask)(void *ctx, const uint8_t *select, size_t len, Commands &out);

enum Outcome {
  NOT_GOOGLE,  // no Google Wallet there: a bank card, an iPhone, a tag
  READ,        // the sealed card is in Result
  CHOOSE,      // the phone is locked, or asks which card to use
  NO_CARD,     // Google Wallet, but no card of ours on it
  REFUSED,     // the phone does not accept Vesopa's reader key (yet)
  NO_SERVER,   // the server did not answer in time
  FAILED,      // it moved away, or answered with something else
};

struct Result {
  uint8_t neg[320];
  size_t negLen = 0;
  uint8_t data[1536];
  size_t dataLen = 0;
  uint16_t sw = 0;  // the last status word, for the log
};

// The payload of the record called `name` in an NDEF message. Null when it is not there.
inline const uint8_t *record(const uint8_t *b, size_t n, const char *name, size_t &len) {
  size_t i = 0;
  while (n - i >= 3) {
    const uint8_t head = b[i++];
    if (head & 0x20) return nullptr;  // in pieces: Smart Tap never is
    const size_t typeLen = b[i++];
    size_t payload;
    if (head & 0x10) {
      payload = b[i++];
    } else {
      if (n - i < 4) return nullptr;
      if (b[i] || b[i + 1]) return nullptr;  // over 64 KB
      payload = (size_t)b[i + 2] << 8 | b[i + 3];
      i += 4;
    }
    size_t idLen = 0;
    if (head & 0x08) {
      if (i >= n) return nullptr;
      idLen = b[i++];
    }
    if (typeLen + idLen > n - i || payload > n - i - typeLen - idLen) return nullptr;
    const uint8_t *type = b + i, *id = b + i + typeLen;
    i += typeLen + idLen;
    const size_t want = strlen(name);
    if ((typeLen == want && !memcmp(type, name, want)) || (idLen == want && !memcmp(id, name, want))) {
      len = payload;
      return b + i;
    }
    i += payload;
    if (head & 0x40) break;
  }
  return nullptr;
}

inline Outcome refused(uint16_t sw) {
  if (sw == 0x9001) return NO_CARD;
  if ((sw >> 8) == 0x93) return CHOOSE;
  if ((sw >> 8) == 0x95) return REFUSED;
  return FAILED;
}

// One go with the phone in the field (after vas::read has said it is not an iPhone).
inline Outcome read(Apdu apdu, Ask ask, void *ctx, Result &out) {
  out.negLen = out.dataLen = 0;
  out.sw = 0;
  static uint8_t r[320];
  static const uint8_t select[] = {0x00, 0xA4, 0x04, 0x00, 0x09, 0xA0, 0x00, 0x00, 0x04, 0x76, 0xD0, 0x00, 0x01, 0x11, 0x00};
  int n = apdu(ctx, select, sizeof(select), r, sizeof(r));
  if (n < 2) return FAILED;
  out.sw = (uint16_t)(r[n - 2] << 8 | r[n - 1]);
  if (out.sw != 0x9000) return (out.sw >> 8) == 0x93 ? CHOOSE : NOT_GOOGLE;
  if (n < 24) return NOT_GOOGLE;  // no random number in it

  static Commands c;
  c.negLen = c.getLen = c.seq = 0;
  if (!ask(ctx, r, (size_t)n - 2, c)) return NO_SERVER;
  if (!c.negLen || !c.getLen || c.seq >= c.getLen) return NO_SERVER;

  n = apdu(ctx, c.neg, c.negLen, r, sizeof(r));
  if (n < 2) return FAILED;
  out.sw = (uint16_t)(r[n - 2] << 8 | r[n - 1]);
  if (out.sw != 0x9000) return refused(out.sw);
  out.negLen = (size_t)n - 2;
  if (out.negLen > sizeof(out.neg)) return FAILED;
  memcpy(out.neg, r, out.negLen);

  // The phone's place in the count, which ours follows.
  size_t l = 0, sl = 0;
  const uint8_t *nrs = record(out.neg, out.negLen, "nrs", l);
  const uint8_t *ses = nrs ? record(nrs, l, "ses", sl) : nullptr;
  if (!ses || sl < 9) return FAILED;
  c.get[c.seq] = (uint8_t)(ses[8] + 1);

  n = apdu(ctx, c.get, c.getLen, r, sizeof(r));
  for (int part = 0; part < 12; part++) {
    if (n < 2) return FAILED;
    out.sw = (uint16_t)(r[n - 2] << 8 | r[n - 1]);
    if (out.sw != 0x9000 && out.sw != 0x9100) return refused(out.sw);
    if (out.dataLen + (size_t)n - 2 > sizeof(out.data)) return FAILED;
    memcpy(out.data + out.dataLen, r, (size_t)n - 2);
    out.dataLen += (size_t)n - 2;
    if (out.sw == 0x9000) return out.dataLen ? READ : NO_CARD;
    static const uint8_t more[] = {0x90, 0xC0, 0x00, 0x00, 0x00};
    n = apdu(ctx, more, sizeof(more), r, sizeof(r));
  }
  return FAILED;
}

}  // namespace gtap
