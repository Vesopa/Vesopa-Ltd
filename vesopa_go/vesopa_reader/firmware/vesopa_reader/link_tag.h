// The reader as a tag (0.13.0): what a phone reads when it is held on a reader
// that offers a link, so the phone opens the page by itself. An NFC Forum
// Type 4 Tag, read-only, with one web address on it. No Arduino in here, so
// test/link_tag_test.cpp runs it on a computer.
#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>

namespace ltag {

constexpr size_t MAX_URL = 200;
constexpr size_t MAX_READ = 0x7F;  // the most a phone may ask for at once

class Tag {
 public:
  // Only https:// addresses of a sensible length.
  bool set(const char *url) {
    len = 0;
    restart();
    if (!url || strncmp(url, "https://", 8) != 0) return false;
    const size_t n = strlen(url + 8);
    if (!n || n > MAX_URL) return false;
    for (size_t i = 0; i < n; i++) if ((uint8_t)url[8 + i] <= 0x20 || (uint8_t)url[8 + i] >= 0x7F) return false;
    // NLEN, then one short record: well known, type "U", 0x04 = "https://".
    const uint8_t head[] = {0x00, (uint8_t)(n + 5), 0xD1, 0x01, (uint8_t)(n + 1), 0x55, 0x04};
    memcpy(file, head, sizeof(head));
    memcpy(file + sizeof(head), url + 8, n);
    len = sizeof(head) + n;
    return true;
  }

  // A phone came on the reader, or another one.
  void restart() { app = false; open = NONE; got = 0; }
  // It has read all of the address.
  bool taken() const { return len && got >= len; }

  // The answer to one command, SW1 SW2 included. out holds at least MAX_READ + 2 bytes.
  size_t answer(const uint8_t *c, size_t n, uint8_t *out) {
    static const uint8_t AID[] = {0xD2, 0x76, 0x00, 0x00, 0x85, 0x01, 0x01};
    if (n < 4 || c[0] != 0x00) return sw(out, 0, 0x6E00);
    if (c[1] == 0xA4) {  // SELECT
      const size_t lc = n > 4 ? c[4] : 0;
      if (n < 5 + lc) return sw(out, 0, 0x6700);
      const uint8_t *d = c + 5;
      if (c[2] == 0x04) {
        open = NONE;
        app = lc == sizeof(AID) && !memcmp(d, AID, lc);
        return sw(out, 0, app ? 0x9000 : 0x6A82);
      }
      open = !app || c[2] != 0x00 || lc != 2 || d[0] != 0xE1 ? NONE : d[1] == 0x03 ? CC : d[1] == 0x04 ? NDEF : NONE;
      return sw(out, 0, open == NONE ? 0x6A82 : 0x9000);
    }
    if (c[1] == 0xB0) {  // READ BINARY
      if (open == NONE) return sw(out, 0, 0x6986);
      if (n < 5) return sw(out, 0, 0x6700);
      const uint8_t *f = open == CC ? CAPS : file;
      const size_t size = open == CC ? sizeof(CAPS) : len, at = (size_t)c[2] << 8 | c[3];
      if (at >= size) return sw(out, 0, 0x6B00);
      size_t want = c[4] ? c[4] : 256;
      if (want > MAX_READ) want = MAX_READ;
      if (want > size - at) want = size - at;
      memcpy(out, f + at, want);
      // Counted only in one go from the start, so half a read is not taken for a whole one.
      if (open == NDEF && at <= got && at + want > got) got = at + want;
      return sw(out, want, 0x9000);
    }
    return sw(out, 0, 0x6D00);  // nothing can be written here
  }

 private:
  enum Open : uint8_t { NONE, CC, NDEF };
  // Capability container: version 2.0, reads of 127 bytes, file E104 of 255 bytes, anyone reads, nobody writes.
  static constexpr uint8_t CAPS[15] = {0x00, 0x0F, 0x20, 0x00, 0x7F, 0x00, 0x7F, 0x04, 0x06, 0xE1, 0x04, 0x00, 0xFF, 0x00, 0xFF};
  uint8_t file[7 + MAX_URL];
  size_t len = 0, got = 0;
  bool app = false;
  Open open = NONE;

  static size_t sw(uint8_t *out, size_t n, uint16_t code) {
    out[n] = (uint8_t)(code >> 8);
    out[n + 1] = (uint8_t)code;
    return n + 2;
  }
};

}  // namespace ltag
