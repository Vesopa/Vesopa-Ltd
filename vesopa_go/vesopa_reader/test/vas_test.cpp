// Reading a membership card from Apple Wallet (vas.h), on a computer:
//   g++ -std=c++17 -Wall -Werror -I firmware/vesopa_reader test/vas_test.cpp -o /tmp/vas_test && /tmp/vas_test
// The iPhone's answers are a published recording of a real one with PassKit's demo card
// (github.com/kormax/apple-vas, examples/traces/VASONLY.READ.log).
#include "vas.h"

#include <cstdio>
#include <string>
#include <vector>

typedef std::vector<uint8_t> Bytes;
static Bytes hex(const std::string &s) {
  Bytes b;
  for (size_t i = 0; i + 1 < s.size(); i += 2) b.push_back((uint8_t)std::stoi(s.substr(i, 2), nullptr, 16));
  return b;
}
static int bad = 0;
#define CHECK(x) do { if (!(x)) { bad++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

static const char *SELECTED = "6f1d50084170706c655061799f210201009f2404e9caede39f23040000003e9000";
static const char *CARD = "70549f2a009f274ec0b77375d3f37956d84a538f28ac2a04b38ddc1a67d3647a4dd30abd736ea1cea8038388692e89db99e4746d872de782395640c536e79a75c47a9343da0af3937f06eeca7a865c4ad05a2c543ad29000";
static const char *DEMO = "03b57cdb3eca0984ba9abdc2fb45d86626d87b39d33c5c6dbbc313a6347a3146";  // sha256("pass.com.passkit.pksamples.nfcdemo")

struct Phone {
  std::vector<Bytes> answers;  // empty: it moved away
  std::vector<Bytes> heard;
};
static int apdu(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap) {
  Phone *p = (Phone *)ctx;
  p->heard.push_back(Bytes(cmd, cmd + len));
  const size_t i = p->heard.size() - 1;
  if (i >= p->answers.size() || p->answers[i].empty() || p->answers[i].size() > cap) return -1;
  memcpy(out, p->answers[i].data(), p->answers[i].size());
  return (int)p->answers[i].size();
}

static uint8_t two[2][32];
static vas::Outcome run(Phone &p, vas::Result &r, size_t passes = 1) { return vas::read(apdu, &p, two, passes, r); }

int main() {
  memset(two[1], 0x11, 32);
  memcpy(two[0], hex(DEMO).data(), 32);
  vas::Result r;

  Phone ok{{hex(SELECTED), hex(CARD)}, {}};
  CHECK(run(ok, r) == vas::READ);
  CHECK(r.len == 0x4e && r.data[0] == 0xc0 && r.data[77] == 0xd2);
  CHECK(ok.heard[0] == hex("00a404000a4f53452e5641532e303100"));
  CHECK(ok.heard[1] == hex(std::string("80ca0101369f220201009f2520") + DEMO + "9f2604008000029f28040100000000"));
  CHECK(ok.heard[1].size() == 5u + ok.heard[1][4] + 1);

  Phone locked{{hex(SELECTED), hex("6287")}, {}};
  CHECK(run(locked, r) == vas::LOCKED && r.len == 0);
  Phone none{{hex(SELECTED), hex("6a83"), hex("6a83")}, {}};
  CHECK(run(none, r, 2) == vas::NO_CARD && none.heard.size() == 3);
  Phone second{{hex(SELECTED), hex("6a83"), hex(CARD)}, {}};
  CHECK(run(second, r, 2) == vas::READ);

  Phone bank{{hex("6a82")}, {}};
  CHECK(run(bank, r) == vas::NOT_APPLE);
  Phone other{{hex("6f0a5008416e64726f6964219000")}, {}};
  CHECK(run(other, r) == vas::NOT_APPLE);
  Phone gone{{hex(SELECTED)}, {}};
  CHECK(run(gone, r) == vas::FAILED);
  Phone away{{}, {}};
  CHECK(run(away, r) == vas::FAILED);

  // Cut short, or lengths that point past the end: refused, never read beyond.
  const Bytes whole = hex(CARD);
  for (size_t n = 0; n + 2 < whole.size(); n++) {
    Bytes cut(whole.begin(), whole.begin() + n);
    cut.push_back(0x90);
    cut.push_back(0x00);
    Phone p{{hex(SELECTED), cut}, {}};
    CHECK(run(p, r) == vas::FAILED);
  }

  // The frame that asks an iPhone for a pass, with its checksum (ISO 14443-3's own examples too).
  const Bytes zero = hex("0000"), ex = hex("1234");
  CHECK(vas::crcA(zero.data(), 2) == 0x1EA0);
  CHECK(vas::crcA(ex.data(), 2) == 0xCF26);
  if (bad) printf("%d failed\n", bad);
  else puts("vas: all passed");
  return bad ? 1 : 0;
}
