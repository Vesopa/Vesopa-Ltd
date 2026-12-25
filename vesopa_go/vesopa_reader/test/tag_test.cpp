// Writing a membership card onto an NFC card, and reading it back (tag.h), on a computer:
//   g++ -std=c++17 -Wall -Werror -I firmware/vesopa_reader test/tag_test.cpp -o /tmp/tag_test && /tmp/tag_test
#include "tag.h"

#include <cstdio>
#include <string>
#include <vector>

static int bad = 0;
#define CHECK(x) do { if (!(x)) { bad++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

static const char *CODE1 = "AbCdEfGhIjKlMnOpQrStUv", *CODE2 = "zYxWvUtSrQpOnMlKjIhG_-";
static std::string url(const char *code) { return std::string("https://go.vesopaepos.com/mc/") + code; }

// A card as the PN532 shows it. writes: how many it takes before it is taken away (-1: all).
struct Sim {
  tag::Kind kind = tag::TYPE2;
  std::vector<uint8_t> mem;
  std::vector<uint8_t> key = {0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF};
  uint8_t uid[7] = {0x04, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6};
  int writes = -1, lockedFrom = 1 << 20, open = -1;
  bool here = true, asleep = false;
  std::vector<int> wrote;

  static Sim ntag(int size, std::vector<uint8_t> start = {0x03, 0x00, 0xFE}) {
    Sim s;
    s.mem.assign(16 + size + 32, 0);
    const uint8_t cc[] = {0xE1, 0x10, (uint8_t)(size / 8), 0x00};
    memcpy(&s.mem[12], cc, 4);
    memcpy(&s.mem[16], start.data(), start.size());
    return s;
  }
  static Sim classic() {
    Sim s;
    s.kind = tag::CLASSIC;
    s.mem.assign(1024, 0);
    for (int sector = 0; sector < 16; sector++) memset(&s.mem[sector * 64 + 48], 0xFF, 6);
    return s;
  }
  tag::Card card();
};
static int io(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap) {
  Sim &s = *(Sim *)ctx;
  if (!s.here || s.asleep) return -1;
  const bool classic = s.kind == tag::CLASSIC;
  const size_t at = cmd[1] * (classic ? 16u : 4u);
  if (cmd[0] == 0x60 && classic) {
    CHECK(len == 12 && !memcmp(cmd + 8, s.uid + 3, 4));
    if (memcmp(cmd + 2, s.key.data(), 6)) { s.asleep = true; return -1; }
    s.open = cmd[1] / 4;
    return 0;
  }
  if (classic && cmd[1] / 4 != s.open) { s.asleep = true; return -1; }
  if (cmd[0] == 0x30) {
    if (at + 16 > s.mem.size() || cap < 16) return -1;
    memcpy(out, &s.mem[at], 16);
    return 16;
  }
  const bool write = (cmd[0] == 0xA0 && classic && len == 18) || (cmd[0] == 0xA2 && !classic && len == 6);
  CHECK(write);
  if (s.writes == 0) { s.here = false; return -1; }
  if (cmd[1] >= s.lockedFrom) { s.asleep = true; return -1; }
  if (s.writes > 0) s.writes--;
  s.wrote.push_back(cmd[1]);
  memcpy(&s.mem[at], cmd + 2, len - 2);
  return 0;
}
static bool again(void *ctx) {
  Sim &s = *(Sim *)ctx;
  s.asleep = false;
  s.open = -1;
  return s.here;
}
tag::Card Sim::card() { return {io, again, this, kind, uid, 7}; }

static std::string on(Sim &s) {
  s.here = true;
  again(&s);
  char c[23];
  return tag::readCode(s.card(), c) ? c : "";
}
static tag::Outcome write(Sim &s, const std::string &u, bool replace = false, std::string *old = nullptr) {
  char o[23];
  const tag::Outcome r = tag::write(s.card(), u.c_str(), replace, o);
  if (old) *old = o;
  return r;
}

int main() {
  std::vector<Sim> kinds = {Sim::ntag(144), Sim::ntag(144, {0x01, 0x03, 0xA0, 0x0C, 0x34, 0x03, 0x00, 0xFE}), Sim::ntag(504), Sim::ntag(888), Sim::classic()};
  for (Sim &fresh : kinds) {
    Sim s = fresh;
    std::string old;
    CHECK(on(s) == "");
    CHECK(write(s, url(CODE1), false, &old) == tag::DONE && old == "");
    CHECK(on(s) == CODE1);
    // Again, for somebody else, and it says whose it was; then wiped; then used again.
    CHECK(write(s, url(CODE2), false, &old) == tag::DONE && old == CODE1);
    CHECK(on(s) == CODE2);
    CHECK(write(s, "", false, &old) == tag::DONE && old == CODE2);
    CHECK(on(s) == "");
    CHECK(write(s, url(CODE1)) == tag::DONE && on(s) == CODE1);

    // Never a page or block that locks anything: the card's own first pages, a sector's keys, the lock
    // and password pages after the user memory.
    for (int w : s.wrote) CHECK(s.kind == tag::CLASSIC ? (w % 4 != 3 && w >= 4 && w <= 10) : (w >= 4 && w < 4 + 24));
    CHECK(!memcmp(&s.mem[0], &fresh.mem[0], 16));

    // Taken away at every possible moment: the new card, the old one, or nothing. Never half of one.
    for (int k = 0; k < 40; k++) {
      Sim t = fresh;
      CHECK(write(t, url(CODE1)) == tag::DONE);
      t.writes = k;
      const tag::Outcome r = write(t, url(CODE2));
      t.writes = -1;
      const std::string got = on(t);
      CHECK(r == tag::DONE ? got == CODE2 : (r == tag::MOVED && (got == "" || got == CODE1 || got == CODE2)));
      CHECK(write(t, url(CODE2)) == tag::DONE && on(t) == CODE2);  // and it is not spoilt
    }
  }

  // Somebody else's card: left alone, unless asked.
  Sim web = Sim::ntag(504, {0x03, 0x0C, 0xD1, 0x01, 0x08, 0x55, 0x03, 'v', 'e', 's', 'o', 'p', 'a', '.', 0xFE});
  CHECK(write(web, url(CODE1)) == tag::FOREIGN && web.wrote.empty());
  CHECK(write(web, url(CODE1), true) == tag::DONE && on(web) == CODE1);
  Sim door = Sim::classic();
  door.mem[64] = 0x42;
  CHECK(write(door, url(CODE1)) == tag::FOREIGN && door.wrote.empty());
  CHECK(write(door, url(CODE1), true) == tag::DONE && on(door) == CODE1);

  Sim keyed = Sim::classic();
  keyed.key = {1, 2, 3, 4, 5, 6};
  CHECK(write(keyed, url(CODE1), true) == tag::PROTECTED && keyed.wrote.empty());
  Sim ndef = Sim::classic();
  ndef.key = {0xD3, 0xF7, 0xD3, 0xF7, 0xD3, 0xF7};
  CHECK(write(ndef, url(CODE1)) == tag::DONE && on(ndef) == CODE1);
  Sim locked = Sim::ntag(144);
  locked.lockedFrom = 4;
  CHECK(write(locked, url(CODE1)) == tag::PROTECTED);
  Sim small = Sim::ntag(48);
  CHECK(write(small, url(CODE1)) == tag::TOO_SMALL && small.wrote.empty());
  Sim gone = Sim::ntag(144);
  gone.here = false;
  CHECK(write(gone, url(CODE1)) == tag::MOVED);

  // look() says when a card could not be read, so that it is asked again and not taken for a plain one.
  {
    char c[23];
    for (Sim s : {Sim::ntag(144), Sim::classic()}) {
      CHECK(tag::look(s.card(), c) == tag::DONE && !c[0]);
      CHECK(write(s, url(CODE1)) == tag::DONE);
      again(&s);
      CHECK(tag::look(s.card(), c) == tag::DONE && !strcmp(c, CODE1));
      s.here = false;
      CHECK(tag::look(s.card(), c) == tag::MOVED && !c[0]);
      s.here = true;
      again(&s);
      CHECK(tag::look(s.card(), c) == tag::DONE && !strcmp(c, CODE1));
    }
    Sim own = Sim::classic();
    own.key = {1, 2, 3, 4, 5, 6};
    CHECK(tag::look(own.card(), c) == tag::PROTECTED && !c[0]);
    Sim phone;
    phone.kind = tag::OTHER;
    CHECK(tag::look(phone.card(), c) == tag::WRONG_CARD && !c[0]);
  }

  CHECK(tag::kindOf(0x08, 4) == tag::CLASSIC && tag::kindOf(0x18, 4) == tag::CLASSIC && tag::kindOf(0x00, 7) == tag::TYPE2);
  CHECK(tag::kindOf(0x20, 4) == tag::OTHER && tag::kindOf(0x28, 4) == tag::OTHER && tag::kindOf(0x00, 4) == tag::OTHER);

  // Only our own address counts, whole and with a proper code.
  uint8_t b[tag::ROOM];
  char c[23];
  CHECK(tag::build((url(CODE1)).c_str(), b, sizeof(b)) == 51);
  for (size_t n = 0; n < 50; n++) CHECK(!tag::code(b, n, c));
  CHECK(tag::code(b, 50, c) && !strcmp(c, CODE1));
  b[40] = '/';
  CHECK(!tag::code(b, 51, c));
  CHECK(tag::build("http://x.y/mc/1", b, sizeof(b)) == 0);
  CHECK(tag::build(("https://" + std::string(120, 'a')).c_str(), b, sizeof(b)) == 0);

  for (const char *code : {"AAAAAAAAAAAAAAAAAAAAAA", "_____________________w", "AbCdEfGhIjKlMnOpQrStUg", "0123456789-_abcdefghiA"}) {
    uint8_t p[16];
    char back[23];
    CHECK(tag::pack(code, p));
    tag::unpack(p, back);
    CHECK(!strcmp(back, code));
  }
  uint8_t p[16];
  CHECK(!tag::pack("not a code at all!!!!!", p));
  if (bad) printf("%d failed\n", bad);
  else puts("tag: all passed");
  return bad ? 1 : 0;
}
