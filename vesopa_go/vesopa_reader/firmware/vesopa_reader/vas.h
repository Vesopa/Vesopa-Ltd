// Membership and loyalty cards in Apple Wallet, by holding the iPhone near the reader (0.11.0;
// owner, 2026-12-23: "a same way to read membership card" as a bank card comes up by itself).
//
// Apple calls it Value Added Services (VAS). Three steps:
//   1. While it looks for a card, the reader also sends a short "passes only" frame
//      (pn532::announce). That is what makes the iPhone bring up the membership card, not the bank card.
//   2. SELECT "OSE.VAS.01", then GET DATA with the SHA-256 of our pass type.
//   3. The iPhone answers with the card number, encrypted to Vesopa's key. The reader cannot read it
//      and passes it on: the key is on the Vesopa server only (vesopa_server/src/reader_apple_pass.js).
//
// Written from public descriptions of the protocol (Apple's own is under its NDA) and checked against
// a published recording of a real iPhone (test/vas_test.cpp). Only the C library here.
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace vas {

typedef int (*Apdu)(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap);

enum Outcome {
  NOT_APPLE,  // no Apple Wallet there: a bank card, an Android phone, a tag
  READ,       // the encrypted card number is in Result
  LOCKED,     // the card is on the screen, waiting for Face ID, Touch ID or the passcode
  NO_CARD,    // an iPhone, but none of our cards was chosen or it has none
  FAILED,     // it moved away, or answered with something else
};

struct Result {
  uint8_t data[160];  // 4 key id, 32 the iPhone's one-time key, then the encrypted time and number
  size_t len = 0;
};

static const size_t MIN_DATA = 4 + 32 + 4 + 1 + 16;

// The value of `tag` (one or two bytes) among the BER-TLV items in b[0..n). Null when not there.
inline const uint8_t *find(const uint8_t *b, size_t n, uint16_t tag, size_t &len) {
  size_t i = 0;
  while (i < n) {
    uint16_t t = b[i++];
    if ((t & 0x1F) == 0x1F) {
      if (i >= n) return nullptr;
      t = (uint16_t)(t << 8 | b[i++]);
    }
    if (i >= n) return nullptr;
    size_t l = b[i++];
    if (l == 0x81) {
      if (i >= n) return nullptr;
      l = b[i++];
    } else if (l > 0x7F) {
      return nullptr;  // nothing here is that long
    }
    if (l > n - i) return nullptr;
    if (t == tag) { len = l; return b + i; }
    i += l;
  }
  return nullptr;
}

// One go with the phone in the field. passes: the SHA-256 of each pass type to ask for, in order.
inline Outcome read(Apdu apdu, void *ctx, const uint8_t (*passes)[32], size_t count, Result &out) {
  out.len = 0;
  uint8_t r[256];
  static const uint8_t select[] = {0x00, 0xA4, 0x04, 0x00, 0x0A, 'O', 'S', 'E', '.', 'V', 'A', 'S', '.', '0', '1', 0x00};
  int n = apdu(ctx, select, sizeof(select), r, sizeof(r));
  if (n < 0) return FAILED;
  if (n < 2 || r[n - 2] != 0x90 || r[n - 1] != 0x00) return NOT_APPLE;
  size_t l = 0;
  const uint8_t *fci = find(r, (size_t)n - 2, 0x6F, l);
  size_t nameLen = 0;
  const uint8_t *name = fci ? find(fci, l, 0x50, nameLen) : nullptr;
  if (!name || nameLen != 8 || memcmp(name, "ApplePay", 8)) return NOT_APPLE;

  Outcome last = NO_CARD;
  for (size_t p = 0; p < count; p++) {
    uint8_t cmd[5 + 54 + 1] = {
        0x80, 0xCA, 0x01, 0x01, 54,
        0x9F, 0x22, 0x02, 0x01, 0x00,  // version 1.0
        0x9F, 0x25, 0x20};
    size_t at = 13;
    memcpy(cmd + at, passes[p], 32);
    at += 32;
    // This reader reads passes only (the last two bits: 2); no more passes after this one.
    static const uint8_t tail[] = {0x9F, 0x26, 0x04, 0x00, 0x80, 0x00, 0x02, 0x9F, 0x28, 0x04, 0x01, 0x00, 0x00, 0x00};
    memcpy(cmd + at, tail, sizeof(tail));
    at += sizeof(tail);
    cmd[at++] = 0x00;
    n = apdu(ctx, cmd, at, r, sizeof(r));
    if (n < 2) return FAILED;
    const uint16_t sw = (uint16_t)(r[n - 2] << 8 | r[n - 1]);
    if (sw == 0x6287) return LOCKED;
    if (sw == 0x6A83) continue;
    if (sw != 0x9000) { last = FAILED; continue; }
    size_t bodyLen = 0, dataLen = 0;
    const uint8_t *body = find(r, (size_t)n - 2, 0x70, bodyLen);
    const uint8_t *data = body ? find(body, bodyLen, 0x9F27, dataLen) : nullptr;
    if (!data || dataLen < MIN_DATA || dataLen > sizeof(out.data)) return FAILED;
    memcpy(out.data, data, dataLen);
    out.len = dataLen;
    return READ;
  }
  return last;
}

// ISO 14443-A checksum, which the PN532 does not add to a frame sent outside a card's own exchange.
inline uint16_t crcA(const uint8_t *b, size_t n) {
  uint16_t crc = 0x6363;
  for (size_t i = 0; i < n; i++) {
    uint8_t x = (uint8_t)(b[i] ^ (crc & 0xFF));
    x = (uint8_t)(x ^ (x << 4));
    crc = (uint16_t)((crc >> 8) ^ ((uint16_t)x << 8) ^ ((uint16_t)x << 3) ^ (x >> 4));
  }
  return crc;
}

}  // namespace vas
