// Membership cards on an ordinary NFC card or tag: written by the reader, and read back in the same tap
// as Wallet cards (0.12.0; owner, 2026-12-25: "writing capabilities for the membership card like Google
// Wallet and Apple Wallet ... I have a NFC card there we can write but not permanently").
//
// What goes on is a short web address, https://<host>/mc/<22 characters>. The 22 characters are random:
// who they stand for is on the Vesopa server only (vesopa_server/src/reader_tags.js), tied to the chip's
// own id. A phone that taps the card opens the address; this reader takes the 22 characters.
//
// Cards it writes:
//   NTAG213/215/216 and other Type 2 tags with room   the usual NDEF place (page 4 on), so phones read it
//   MIFARE Classic with its factory keys              the same bytes in sectors 1 and 2; phones do not
//                                                     read these, Vesopa Readers do
// Nothing is ever locked: lock bits, one-time bits, passwords and a card's keys are not touched, so the
// card can be written again or wiped. The length is written last, so a card taken away half way holds
// nothing rather than half a card. A card that holds something else is left alone unless asked.
//
// Only the C library here, so test/tag_test.cpp runs it on a computer.
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace tag {

// One command to the card in the field (PN532 InDataExchange); its answer's length, or -1.
typedef int (*Exchange)(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap);
// Finds the same card again: a MIFARE Classic goes quiet after a refused key.
typedef bool (*Again)(void *ctx);

enum Kind { OTHER, TYPE2, CLASSIC };
enum Outcome {
  DONE,
  FOREIGN,    // it holds something that is not ours
  PROTECTED,  // it will not be written: a lock, a password or its own keys
  TOO_SMALL,
  MOVED,      // taken away, or held too loosely: try again
  WRONG_CARD, // a phone, a bank card, or a kind this does not write
};

static const size_t CODE = 22;       // the characters after /mc/
static const size_t ROOM = 96;       // two MIFARE Classic sectors, or 24 pages
static const uint8_t URI = 0x55, HTTPS = 0x04;

struct Card {
  Exchange io;
  Again again;
  void *ctx;
  Kind kind;
  const uint8_t *uid;
  size_t uidLen;
};

inline Kind kindOf(uint8_t sak, size_t uidLen) {
  if (sak == 0x08 || sak == 0x18 || sak == 0x09 || sak == 0x88 || sak == 0x28 || sak == 0x38) return sak & 0x20 ? OTHER : CLASSIC;
  return sak == 0x00 && uidLen == 7 ? TYPE2 : OTHER;
}

inline bool codeChar(char c) { return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '-' || c == '_'; }

// The bytes for a url ("https://..."), or for a wiped card (""): an NDEF message in its wrapper. 0: no.
inline size_t build(const char *url, uint8_t *out, size_t cap) {
  const size_t n = strlen(url);
  if (!n) {
    if (cap < 3) return 0;
    out[0] = 0x03; out[1] = 0x00; out[2] = 0xFE;
    return 3;
  }
  if (n < 9 || strncmp(url, "https://", 8)) return 0;
  const size_t rest = n - 8;
  if (rest > 200 || rest + 8 > cap) return 0;
  const uint8_t head[] = {0x03, (uint8_t)(rest + 5), 0xD1, 0x01, (uint8_t)(rest + 1), URI, HTTPS};
  memcpy(out, head, sizeof(head));
  memcpy(out + sizeof(head), url + 8, rest);
  out[sizeof(head) + rest] = 0xFE;
  return sizeof(head) + rest + 1;
}

// Where the NDEF message's wrapper starts, after any that describe the tag itself. -1: there is none.
inline int wrapper(const uint8_t *b, size_t n) {
  size_t i = 0;
  while (i + 1 < n) {
    if (b[i] == 0x00) { i++; continue; }
    if (b[i] == 0x03) return (int)i;
    if (b[i] != 0x01 && b[i] != 0x02) return -1;
    i += 2 + b[i + 1];
  }
  return -1;
}

// The code of a card Vesopa wrote, or false. b: from the start of the card's memory.
inline bool code(const uint8_t *b, size_t n, char out[CODE + 1]) {
  const int at = wrapper(b, n);
  if (at < 0) return false;
  const uint8_t *p = b + at;
  const size_t have = n - (size_t)at;
  if (have < 7 || p[1] < 5 + 4 + CODE || (size_t)p[1] + 2 > have) return false;
  if (p[2] != 0xD1 || p[3] != 0x01 || p[4] != p[1] - 4 || p[5] != URI || p[6] != HTTPS) return false;
  const char *url = (const char *)p + 7;
  const size_t len = (size_t)p[4] - 1;
  if (len < 4 + CODE || memcmp(url + len - CODE - 4, "/mc/", 4)) return false;
  for (size_t i = 0; i < CODE; i++) if (!codeChar(url[len - CODE + i])) return false;
  memcpy(out, url + len - CODE, CODE);
  out[CODE] = 0;
  return true;
}

// 22 characters <-> 16 bytes, as an always-on reader keeps a tap (base64url).
inline bool pack(const char *code, uint8_t out[16]) {
  uint32_t v = 0;
  int bits = 0;
  size_t n = 0;
  for (size_t i = 0; i < CODE; i++) {
    const char c = code[i];
    const int x = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52 : c == '-' ? 62 : c == '_' ? 63 : -1;
    if (x < 0) return false;
    v = v << 6 | (uint32_t)x;
    bits += 6;
    if (bits >= 8) { bits -= 8; if (n < 16) out[n++] = (uint8_t)(v >> bits); }
  }
  return n == 16;
}
inline void unpack(const uint8_t b[16], char out[CODE + 1]) {
  static const char *A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  uint32_t v = 0;
  int bits = 0;
  size_t n = 0;
  for (size_t i = 0; i < 16; i++) {
    v = v << 8 | b[i];
    bits += 8;
    while (bits >= 6) { bits -= 6; out[n++] = A[v >> bits & 63]; }
  }
  out[n++] = A[v << (6 - bits) & 63];
  out[n] = 0;
}

// ---- The card's memory, 16 bytes at a time, as if it were one piece ----------------------------------

inline uint8_t blockOf(size_t i) { return (uint8_t)(4 + i / 3 * 4 + i % 3); }  // MIFARE Classic: 4 5 6, 8 9 10

// Opens the sector a block is in. MIFARE Classic only: the factory key, then the public NDEF one.
inline Outcome enter(const Card &c, uint8_t block) {
  static const uint8_t KEYS[][6] = {{0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF}, {0xD3, 0xF7, 0xD3, 0xF7, 0xD3, 0xF7}};
  for (const auto &key : KEYS) {
    uint8_t cmd[12] = {0x60, block};
    memcpy(cmd + 2, key, 6);
    memcpy(cmd + 8, c.uid + (c.uidLen >= 7 ? c.uidLen - 4 : 0), 4);
    uint8_t r[4];
    if (c.io(c.ctx, cmd, sizeof(cmd), r, sizeof(r)) >= 0) return DONE;
    if (!c.again || !c.again(c.ctx)) return MOVED;
  }
  return PROTECTED;
}

inline Outcome get16(const Card &c, size_t i, uint8_t out[16]) {
  if (c.kind == CLASSIC && i % 3 == 0) {
    const Outcome o = enter(c, blockOf(i));
    if (o != DONE) return o;
  }
  const uint8_t cmd[] = {0x30, c.kind == CLASSIC ? blockOf(i) : (uint8_t)(4 + i * 4)};
  uint8_t r[24];
  const int n = c.io(c.ctx, cmd, sizeof(cmd), r, sizeof(r));
  if (n < 16) return MOVED;
  memcpy(out, r, 16);
  return DONE;
}

// Reads the start of the card: at least 16 bytes, and all of our message when there is one.
inline Outcome load(const Card &c, uint8_t out[ROOM], size_t &n) {
  n = 0;
  size_t want = 16;
  for (size_t i = 0; i * 16 < want && i * 16 < ROOM; i++) {
    const Outcome o = get16(c, i, out + i * 16);
    if (o != DONE) return o;
    n = (i + 1) * 16;
    const int at = wrapper(out, n);
    if (at >= 0 && (size_t)at + 1 < n) want = (size_t)at + 2 + out[at + 1];
  }
  return DONE;
}

// The code on the card in the field, if a Vesopa Reader wrote it.
inline bool readCode(const Card &c, char out[CODE + 1]) {
  if (c.kind == OTHER) return false;
  uint8_t b[ROOM];
  size_t n;
  return load(c, b, n) == DONE && code(b, n, out);
}

// The same, saying whether the card could be read at all: DONE (out is "" when it is not one of ours), or
// not this time. A card held loosely fails as one with its own keys does, so ask again before believing it.
inline Outcome look(const Card &c, char out[CODE + 1]) {
  out[0] = 0;
  if (c.kind == OTHER) return WRONG_CARD;
  uint8_t b[ROOM];
  size_t n;
  const Outcome o = load(c, b, n);
  if (o == DONE && !code(b, n, out)) out[0] = 0;
  return o;
}

inline bool blank(const uint8_t *b, size_t n) {
  const int at = wrapper(b, n);
  if (at >= 0) return b[at + 1] == 0;
  for (size_t i = 0; i < n; i++) if (b[i] != 0x00 && b[i] != 0xFF) return false;
  return true;
}

// Writes data over the card's memory from its start; whole pages or blocks. first: only the piece that
// holds byte `only` (the length), or everything but it.
inline Outcome put(const Card &c, const uint8_t *data, size_t n, size_t only, bool first) {
  const size_t step = c.kind == CLASSIC ? 16 : 4;
  size_t open = (size_t)-1;
  for (size_t at = 0; at < n; at += step) {
    if ((only / step == at / step) != first) continue;
    uint8_t cmd[18] = {0};
    size_t len;
    if (c.kind == CLASSIC) {
      const size_t i = at / 16;
      if (i / 3 != open) {
        const Outcome o = enter(c, blockOf(i));
        if (o != DONE) return o;
        open = i / 3;
      }
      cmd[0] = 0xA0;
      cmd[1] = blockOf(i);
      len = 18;
    } else {
      cmd[0] = 0xA2;
      cmd[1] = (uint8_t)(4 + at / 4);
      len = 6;
    }
    memcpy(cmd + 2, data + at, n - at < step ? n - at : step);
    uint8_t r[4];
    if (c.io(c.ctx, cmd, len, r, sizeof(r)) < 0) return c.again && c.again(c.ctx) ? PROTECTED : MOVED;
  }
  return DONE;
}

// Puts url on the card ("" wipes it). old: the code that was on it, or "". The card is read back before
// this says DONE.
inline Outcome write(const Card &c, const char *url, bool replace, char old[CODE + 1]) {
  old[0] = 0;
  if (c.kind == OTHER) return WRONG_CARD;
  uint8_t was[ROOM], now[ROOM];
  size_t n = 0;
  Outcome o = load(c, was, n);
  if (o != DONE) return o;
  const bool ours = code(was, n, old);
  if (!ours && !blank(was, n) && !replace) return FOREIGN;

  // What the tag says about itself (NTAG213 leaves the factory with one such note) stays in front.
  const int at = wrapper(was, n);
  size_t keep = c.kind == TYPE2 && at > 0 && at <= 16 ? (size_t)at : 0;
  memcpy(now, was, keep);
  const size_t len = build(url, now + keep, sizeof(now) - keep);
  if (!len) return TOO_SMALL;
  const size_t total = keep + len;
  if (c.kind == TYPE2) {
    // Page 3 says how much room there is, in eights of bytes; a tag that says nothing has 48.
    const uint8_t cmd[] = {0x30, 0x03};
    uint8_t r[24];
    if (c.io(c.ctx, cmd, sizeof(cmd), r, sizeof(r)) < 16) return MOVED;
    if (total > (r[0] == 0xE1 ? (size_t)r[2] * 8 : 48)) return TOO_SMALL;
  }

  const size_t lenAt = keep + 1;
  const uint8_t real = now[lenAt];
  now[lenAt] = 0;  // nothing on it until the rest is there
  if ((o = put(c, now, total, lenAt, true)) != DONE) return o;
  now[lenAt] = real;
  if ((o = put(c, now, total, lenAt, false)) != DONE) return o;
  if ((o = put(c, now, total, lenAt, true)) != DONE) return o;

  uint8_t check[ROOM];
  size_t m = 0;
  if ((o = load(c, check, m)) != DONE) return o;
  return m >= keep + 2 + real && !memcmp(check, now, keep + 2 + real) ? DONE : MOVED;
}

}  // namespace tag
