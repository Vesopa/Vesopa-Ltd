// The link a phone reads off the reader, asked for as Android and iPhones do.
//   g++ -std=c++17 -Wall -Werror -I firmware/vesopa_reader test/link_tag_test.cpp -o /tmp/link_tag_test && /tmp/link_tag_test
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "link_tag.h"

#define CHECK(x) do { if (!(x)) { printf("FAILED line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
using Bytes = std::vector<uint8_t>;

static Bytes ask(ltag::Tag &t, Bytes c) {
  uint8_t out[ltag::MAX_READ + 2];
  const size_t n = t.answer(c.data(), c.size(), out);
  CHECK(n >= 2 && n <= sizeof(out));
  return Bytes(out, out + n);
}
static bool ok(const Bytes &r) { return r[r.size() - 2] == 0x90 && r.back() == 0x00; }
static const Bytes APP = {0x00, 0xA4, 0x04, 0x00, 0x07, 0xD2, 0x76, 0x00, 0x00, 0x85, 0x01, 0x01, 0x00};

// Reads the whole address in steps of `step`, as a phone does; "" when it cannot.
static std::string readUrl(ltag::Tag &t, size_t step) {
  if (!ok(ask(t, APP)) || !ok(ask(t, {0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x03}))) return "";
  const Bytes cc = ask(t, {0x00, 0xB0, 0x00, 0x00, 0x0F});
  CHECK(ok(cc) && cc.size() == 17 && cc[9 - 2] == 0x04 && cc[9] == 0xE1 && cc[10] == 0x04 && cc[14] == 0xFF);
  if (!ok(ask(t, {0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x04}))) return "";
  const Bytes l = ask(t, {0x00, 0xB0, 0x00, 0x00, 0x02});
  CHECK(ok(l) && l.size() == 4);
  const size_t len = l[0] << 8 | l[1];
  Bytes msg;
  while (msg.size() < len) {
    CHECK(!t.taken());
    const size_t at = 2 + msg.size(), want = len - msg.size() < step ? len - msg.size() : step;
    const Bytes r = ask(t, {0x00, 0xB0, (uint8_t)(at >> 8), (uint8_t)at, (uint8_t)want});
    CHECK(ok(r) && r.size() > 2);
    msg.insert(msg.end(), r.begin(), r.end() - 2);
  }
  CHECK(msg.size() == len && msg[0] == 0xD1 && msg[1] == 1 && msg[2] == len - 4 && msg[3] == 'U' && msg[4] == 0x04);
  return "https://" + std::string(msg.begin() + 5, msg.end());
}

int main() {
  ltag::Tag t;
  const std::string url = "https://openbankingdemo.vesopa.com/p/abcdefghijklmnopqrstuv";
  for (size_t step : {1u, 15u, 59u, 127u, 255u}) {
    CHECK(t.set(url.c_str()));
    CHECK(readUrl(t, step) == url);
    CHECK(t.taken());
    t.restart();
    CHECK(!t.taken());
  }
  const std::string longest = "https://" + std::string(ltag::MAX_URL, 'a');
  CHECK(t.set(longest.c_str()) && readUrl(t, 127) == longest && t.taken());

  // Only a web address that fits.
  for (const std::string &bad : {std::string(""), std::string("https://"), std::string("http://x.com"), std::string("tel:123"), longest + "a", std::string("https://a b")}) {
    CHECK(!t.set(bad.c_str()));
    CHECK(!t.taken());
  }
  CHECK(!t.set(nullptr));

  // Questions out of order, of the wrong length, or not ours.
  CHECK(t.set(url.c_str()));
  CHECK(!ok(ask(t, {0x00, 0xB0, 0x00, 0x00, 0x0F})));                          // nothing chosen
  CHECK(!ok(ask(t, {0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x04})));              // a file before the application
  CHECK(!ok(ask(t, {0x00, 0xA4, 0x04, 0x00, 0x07, 0xA0, 0, 0, 0, 3, 0x10, 0x10})));  // a bank card application
  CHECK(ok(ask(t, APP)));
  CHECK(!ok(ask(t, {0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x05})));
  CHECK(ok(ask(t, {0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x04})));
  CHECK(!ok(ask(t, {0x00, 0xB0, 0x7F, 0xFF, 0x10})));                          // past the end
  CHECK(!ok(ask(t, {0x00, 0xD6, 0x00, 0x00, 0x01, 0x00})));                    // writing
  CHECK(ask(t, {0x00, 0xB0, 0x00, 0x05, 0x00}).size() > 2 && !t.taken());      // the end alone is not all of it
  for (const Bytes &c : {Bytes{}, Bytes{0x00}, Bytes{0x00, 0xA4, 0x04}, Bytes{0x00, 0xA4, 0x04, 0x00, 0x07, 0xD2}, Bytes{0x00, 0xB0, 0x00, 0x00}, Bytes{0x90, 0x60, 0x00, 0x00, 0x00}}) CHECK(!ok(ask(t, c)));
  printf("link_tag: all good\n");
}
