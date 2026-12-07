// Reading a contactless bank card or a phone's wallet (Apple Pay, Google
// Pay) far enough for a TEST payment: which scheme, the last four digits,
// the expiry, and whether it was a phone or watch.
//
// This is not a payment kernel. Nothing here is certified (EMV L1/L2, PCI
// PTS), no cryptogram goes to a bank, and no money moves. The whole card
// number is held only in this function's memory, wiped before it returns,
// and never printed or sent.
//
// Plain C++ with no Arduino calls, so it is tested on a computer
// (vesopa_reader/test/emv_test.cpp) with recorded card replies.
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace emv {

// Sends an APDU, puts the reply (data + SW1 SW2) in out, returns its length or -1.
typedef int (*ApduFn)(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap);

struct Card {
  char scheme[12] = {0};  // visa, mastercard, maestro, amex, discover, jcb, unionpay, diners, other
  char last4[5] = {0};
  char expiry[6] = {0};   // MM/YY
  char label[33] = {0};   // the application's own label, e.g. "VISA DEBIT"
  bool wallet = false;    // a phone or a watch, as the card says
  bool ok = false;
  char error[72] = {0};
};

// ---- TLV -------------------------------------------------------------------

struct Tlv {
  uint32_t tag;
  const uint8_t *value;
  size_t len;
};

// The next TLV at p (within end); false at the end or on bad data.
inline bool nextTlv(const uint8_t *&p, const uint8_t *end, Tlv &t) {
  while (p < end && (*p == 0x00 || *p == 0xFF)) p++;  // padding
  if (p >= end) return false;
  uint32_t tag = *p++;
  if ((tag & 0x1F) == 0x1F) {
    do {
      if (p >= end) return false;
      tag = (tag << 8) | *p;
    } while (*p++ & 0x80);
  }
  if (p >= end) return false;
  size_t len = *p++;
  if (len & 0x80) {
    const int n = len & 0x7F;
    if (n < 1 || n > 2 || p + n > end) return false;
    len = 0;
    for (int i = 0; i < n; i++) len = (len << 8) | *p++;
  }
  if (p + len > end) return false;
  t.tag = tag;
  t.value = p;
  t.len = len;
  p += len;
  return true;
}

inline bool constructed(uint32_t tag) {
  while (tag > 0xFF) tag >>= 8;
  return tag & 0x20;
}

// Finds `want` anywhere inside data (descending into constructed tags).
inline bool find(const uint8_t *data, size_t len, uint32_t want, Tlv &out) {
  const uint8_t *p = data, *end = data + len;
  Tlv t;
  while (nextTlv(p, end, t)) {
    if (t.tag == want) { out = t; return true; }
    if (constructed(t.tag) && find(t.value, t.len, want, out)) return true;
  }
  return false;
}

// ---- Reading ---------------------------------------------------------------

inline bool swOk(const uint8_t *r, int n) { return n >= 2 && r[n - 2] == 0x90 && r[n - 1] == 0x00; }

inline void schemeOf(const uint8_t *aid, size_t len, char *out) {
  struct { uint8_t rid[5]; const char *name; } ids[] = {
      {{0xA0, 0x00, 0x00, 0x00, 0x03}, "visa"},     {{0xA0, 0x00, 0x00, 0x00, 0x04}, "mastercard"},
      {{0xA0, 0x00, 0x00, 0x00, 0x25}, "amex"},     {{0xA0, 0x00, 0x00, 0x01, 0x52}, "discover"},
      {{0xA0, 0x00, 0x00, 0x00, 0x65}, "jcb"},      {{0xA0, 0x00, 0x00, 0x03, 0x33}, "unionpay"},
  };
  strcpy(out, "other");
  if (len < 5) return;
  for (auto &i : ids) {
    if (memcmp(aid, i.rid, 5) == 0) {
      strcpy(out, i.name);
      // Maestro is Mastercard's RID with its own PIX.
      if (len >= 7 && aid[4] == 0x04 && aid[5] == 0x30 && aid[6] == 0x60) strcpy(out, "maestro");
      return;
    }
  }
}

// Wipes a buffer in a way the compiler keeps.
inline void wipe(void *p, size_t n) {
  volatile uint8_t *v = (volatile uint8_t *)p;
  while (n--) *v++ = 0;
}

// Takes the PAN (BCD, padded with F) and expiry (YYMM BCD) into the card.
inline void takePan(const uint8_t *pan, size_t len, Card &card) {
  char digits[20];
  size_t n = 0;
  for (size_t i = 0; i < len && n < 19; i++) {
    const uint8_t hi = pan[i] >> 4, lo = pan[i] & 0x0F;
    if (hi > 9) break;
    digits[n++] = '0' + hi;
    if (lo > 9) break;
    if (n < 19) digits[n++] = '0' + lo;
  }
  if (n >= 12) {
    memcpy(card.last4, digits + n - 4, 4);
    card.last4[4] = 0;
  }
  wipe(digits, sizeof(digits));
}

inline void takeExpiryYYMM(uint8_t yy, uint8_t mm, Card &card) {
  if ((mm >> 4) > 1 || (mm & 0x0F) > 9 || (yy >> 4) > 9 || (yy & 0x0F) > 9) return;
  card.expiry[0] = '0' + (mm >> 4); card.expiry[1] = '0' + (mm & 0x0F); card.expiry[2] = '/';
  card.expiry[3] = '0' + (yy >> 4); card.expiry[4] = '0' + (yy & 0x0F); card.expiry[5] = 0;
}

// Track 2 equivalent (57): PAN D YYMM ...
inline void takeTrack2(const uint8_t *t2, size_t len, Card &card) {
  char digits[40];
  size_t n = 0;
  for (size_t i = 0; i < len && n + 1 < sizeof(digits); i++) {
    digits[n++] = "0123456789ABCDEF"[t2[i] >> 4];
    digits[n++] = "0123456789ABCDEF"[t2[i] & 0x0F];
  }
  size_t sep = 0;
  while (sep < n && digits[sep] != 'D') sep++;
  if (sep >= 12 && sep <= 19) {
    if (!card.last4[0]) { memcpy(card.last4, digits + sep - 4, 4); card.last4[4] = 0; }
    if (!card.expiry[0] && sep + 4 < n) {
      const char *e = digits + sep + 1;  // YYMM
      if (e[2] >= '0' && e[2] <= '1') {
        card.expiry[0] = e[2]; card.expiry[1] = e[3]; card.expiry[2] = '/'; card.expiry[3] = e[0]; card.expiry[4] = e[1]; card.expiry[5] = 0;
      }
    }
  }
  wipe(digits, sizeof(digits));
}

// What a reply says about the card: PAN, track 2, expiry, form factor.
inline void takeFrom(const uint8_t *r, size_t n, Card &card) {
  Tlv t;
  if (!card.last4[0] && find(r, n, 0x5A, t)) takePan(t.value, t.len, card);
  if (find(r, n, 0x57, t)) takeTrack2(t.value, t.len, card);
  if (!card.expiry[0] && find(r, n, 0x5F24, t) && t.len == 3) takeExpiryYYMM(t.value[0], t.value[1], card);
  // Visa's Form Factor Indicator: bits 5-1 of the first byte, 3 a phone, 4 a watch or band.
  if (find(r, n, 0x9F6E, t) && t.len >= 1 && !(card.scheme[0] == 'm')) {
    const uint8_t ff = t.value[0] & 0x1F;
    if (ff == 0x03 || ff == 0x04) card.wallet = true;
  }
}

// Terminal data for the card's PDOL: a UK test terminal, amount in pence.
inline size_t pdolValue(uint32_t tag, size_t len, uint8_t *out, uint32_t amountMinor, const uint8_t un[4], const uint8_t date[3]) {
  memset(out, 0, len);
  uint8_t v[16] = {0};
  size_t vl = 0;
  switch (tag) {
    case 0x9F66: v[0] = 0xB6; v[1] = 0x20; v[2] = 0xC0; v[3] = 0x00; vl = 4; break;  // TTQ: contactless EMV, online, CVM
    case 0x9F02: {  // amount, 6 bytes BCD
      uint32_t a = amountMinor;
      for (int i = 5; i >= 0; i--) { v[i] = (uint8_t)((a % 10) | ((a / 10 % 10) << 4)); a /= 100; }
      vl = 6;
      break;
    }
    case 0x9F1A: case 0x5F2A: v[0] = 0x08; v[1] = 0x26; vl = 2; break;  // United Kingdom, GBP
    case 0x9A: memcpy(v, date, 3); vl = 3; break;
    case 0x9F37: memcpy(v, un, 4); vl = 4; break;
    case 0x9F35: v[0] = 0x22; vl = 1; break;  // attended, online
    case 0x9F33: v[0] = 0xE0; v[1] = 0x08; v[2] = 0xC8; vl = 3; break;
    case 0x9F40: v[0] = 0x60; v[1] = 0x00; v[2] = 0xF0; v[3] = 0xA0; v[4] = 0x01; vl = 5; break;
    case 0x9F4E: memcpy(v, "VESOPA TEST", 11); vl = 11; break;
    default: break;  // TVR, transaction type and the rest: zeros
  }
  memcpy(out, v, vl < len ? vl : len);
  return len;
}

// Reads the card in the field. un: 4 random bytes; date: YYMMDD as BCD.
inline Card read(ApduFn apdu, void *ctx, uint32_t amountMinor, const uint8_t un[4], const uint8_t date[3]) {
  Card card;
  static uint8_t r[300];
  // Every way out of here wipes what the card said.
  struct Wiper { ~Wiper() { wipe(r, sizeof(r)); } } wiper;
  (void)wiper;
  uint8_t cmd[260];
  int n;

  // 1. The payment directory (PPSE).
  static const uint8_t ppse[] = {0x00, 0xA4, 0x04, 0x00, 0x0E, '2', 'P', 'A', 'Y', '.', 'S', 'Y', 'S', '.', 'D', 'D', 'F', '0', '1', 0x00};
  n = apdu(ctx, ppse, sizeof(ppse), r, sizeof(r));
  if (!swOk(r, n)) { strcpy(card.error, "Not a payment card"); return card; }

  // 2. The application with the best priority (87), else the first.
  uint8_t aid[16];
  size_t aidLen = 0;
  {
    Tlv dir;
    if (!find(r, n - 2, 0xBF0C, dir)) { strcpy(card.error, "No payment application"); return card; }
    const uint8_t *p = dir.value, *end = dir.value + dir.len;
    Tlv e;
    int best = 256;
    while (nextTlv(p, end, e)) {
      if (e.tag != 0x61) continue;
      Tlv a, pr, l;
      if (!find(e.value, e.len, 0x4F, a) || a.len > sizeof(aid) || a.len < 5) continue;
      const int prio = find(e.value, e.len, 0x87, pr) && pr.len == 1 ? (pr.value[0] & 0x0F) : 15;
      if (prio < best) {
        best = prio;
        memcpy(aid, a.value, a.len);
        aidLen = a.len;
        if (find(e.value, e.len, 0x50, l)) {
          const size_t m = l.len < sizeof(card.label) - 1 ? l.len : sizeof(card.label) - 1;
          memcpy(card.label, l.value, m);
          card.label[m] = 0;
        }
      }
    }
    if (!aidLen) { strcpy(card.error, "No payment application"); return card; }
  }
  schemeOf(aid, aidLen, card.scheme);

  // 3. Select it, and read its PDOL.
  cmd[0] = 0x00; cmd[1] = 0xA4; cmd[2] = 0x04; cmd[3] = 0x00; cmd[4] = (uint8_t)aidLen;
  memcpy(cmd + 5, aid, aidLen);
  cmd[5 + aidLen] = 0x00;
  n = apdu(ctx, cmd, 6 + aidLen, r, sizeof(r));
  if (!swOk(r, n)) { strcpy(card.error, "The card refused the application"); return card; }
  uint8_t pdol[64];
  size_t pdolLen = 0;
  {
    Tlv t;
    if (find(r, n - 2, 0x9F38, t) && t.len <= sizeof(pdol)) { memcpy(pdol, t.value, t.len); pdolLen = t.len; }
    Tlv l;
    if (!card.label[0] && find(r, n - 2, 0x50, l)) {
      const size_t m = l.len < sizeof(card.label) - 1 ? l.len : sizeof(card.label) - 1;
      memcpy(card.label, l.value, m);
      card.label[m] = 0;
    }
  }

  // 4. Get Processing Options with the terminal's data.
  uint8_t data[200];
  size_t dl = 0;
  {
    const uint8_t *p = pdol, *end = pdol + pdolLen;
    while (p < end) {
      uint32_t tag = *p++;
      if ((tag & 0x1F) == 0x1F) {
        do { if (p >= end) break; tag = (tag << 8) | *p; } while (*p++ & 0x80);
      }
      if (p >= end) break;
      const size_t len = *p++;
      if (dl + len > sizeof(data)) break;
      dl += pdolValue(tag, len, data + dl, amountMinor, un, date);
    }
  }
  cmd[0] = 0x80; cmd[1] = 0xA8; cmd[2] = 0x00; cmd[3] = 0x00; cmd[4] = (uint8_t)(dl + 2);
  cmd[5] = 0x83; cmd[6] = (uint8_t)dl;
  memcpy(cmd + 7, data, dl);
  cmd[7 + dl] = 0x00;
  n = apdu(ctx, cmd, 8 + dl, r, sizeof(r));
  if (n >= 2 && r[n - 2] == 0x69 && r[n - 1] == 0x84) {
    // A phone that has not been unlocked for this payment yet.
    strcpy(card.error, "Unlock the phone for Apple Pay or Google Pay, then tap again");
    return card;
  }
  if (!swOk(r, n)) { strcpy(card.error, "The card declined the test"); return card; }
  takeFrom(r, n - 2, card);

  // 5. The records the card points to (AFL), until the number is found.
  if (!card.last4[0]) {
    Tlv afl;
    uint8_t list[64];
    size_t listLen = 0;
    if (find(r, n - 2, 0x94, afl) && afl.len <= sizeof(list)) {
      memcpy(list, afl.value, afl.len);
      listLen = afl.len;
    } else if (r[0] == 0x80 && n > 4) {
      // Format 1: AIP (2 bytes) then AFL.
      const size_t total = r[1];
      if (total >= 2 && total - 2 <= sizeof(list) && (size_t)n >= total + 4) {
        memcpy(list, r + 4, total - 2);
        listLen = total - 2;
      }
    }
    for (size_t i = 0; i + 3 < listLen && !card.last4[0]; i += 4) {
      const uint8_t sfi = list[i] >> 3;
      for (uint8_t rec = list[i + 1]; rec && rec <= list[i + 2] && !card.last4[0]; rec++) {
        const uint8_t rr[] = {0x00, 0xB2, rec, (uint8_t)((sfi << 3) | 0x04), 0x00};
        n = apdu(ctx, rr, sizeof(rr), r, sizeof(r));
        if (swOk(r, n)) takeFrom(r, n - 2, card);
      }
    }
  }
  card.ok = card.last4[0] != 0;
  if (!card.ok) strcpy(card.error, "Could not read the card number");
  return card;
}

}  // namespace emv
