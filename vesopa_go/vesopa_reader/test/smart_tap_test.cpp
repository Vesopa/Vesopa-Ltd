// Reading a membership card from Google Wallet (smart_tap.h), on a computer:
//   g++ -std=c++17 -Wall -Werror -I firmware/vesopa_reader test/smart_tap_test.cpp -o /tmp/smart_tap_test && /tmp/smart_tap_test
// The phone's answers are a recording of vesopa_go/tool/smarttap/wallet_sim.js (made for this test, with a
// key made for it) talking to vesopa_server/src/reader_smart_tap.js, which opened the card in it.
#include "smart_tap.h"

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

static const char *SELECTED =
    "00000001d403216d646e041fa7775bfe656ac6c88efdb05e3f4a2a9136a28db6722d6df957827c3fa65aa39000";
static const char *NEG =
    "90530000bdd403b76e6772000194030a736573bfaf001047883768010154039f6370723502c656b0e355e0da157ecab526ec"
    "93a3effcecd8ec29ad989a57cf80fa3ac30102246a31645d4c69d8bca0ec047d299ab1765a8d4d675c396e0a3b0dea379843"
    "3a00000002940348736967043045022100f10c40188387e2c522cb22b1713eaf43fc4ac9e5000cc2d0e36d073bd5ed7a2d02"
    "2035f6ea4c7209ceba7672081778b4576b3fecf436e176047f11310432f6458e31540305636c6404034d8ed000";
static const char *GET =
    "9050000036d40330737271000194030a736573bfaf001047883768020114030b6d6572d40305636c6404034d8ed054030773"
    "6c72d403017374720000";
static const size_t SEQ = 27;
static const char *NEGOTIATED =
    "d403376e727394030a736573bfaf001047883768010154032164706b021e655cc1f919f8b7a76074437674c0fd9bd155dc4b"
    "f462573add1f36ca93ae679000";
static const char *PART1 =
    "d4037173727394030a736573bfaf001047883768030154035b72656200097945660cb8c5402646e59100";
static const char *PART2 =
    "dab943adde9b9456c9f7bcb006fb52b7665bce21086325cdbe0feb3c15fe878f6f068b8df930799244fd6bdaac76604b7d34"
    "162f7eda83552723e16d140009acc400cf54869d52ef64028e3f5616a79000";

struct Phone {
  std::vector<Bytes> answers;  // empty: it moved away
  bool server = true;
  std::vector<Bytes> heard;
  Bytes asked;
};
static int apdu(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap) {
  Phone *p = (Phone *)ctx;
  p->heard.push_back(Bytes(cmd, cmd + len));
  const size_t i = p->heard.size() - 1;
  if (i >= p->answers.size() || p->answers[i].empty() || p->answers[i].size() > cap) return -1;
  memcpy(out, p->answers[i].data(), p->answers[i].size());
  return (int)p->answers[i].size();
}
static bool ask(void *ctx, const uint8_t *select, size_t len, gtap::Commands &c) {
  Phone *p = (Phone *)ctx;
  p->asked = Bytes(select, select + len);
  if (!p->server) return false;
  const Bytes neg = hex(NEG), get = hex(GET);
  memcpy(c.neg, neg.data(), c.negLen = neg.size());
  memcpy(c.get, get.data(), c.getLen = get.size());
  c.seq = SEQ;
  return true;
}
static gtap::Result r;
static gtap::Outcome run(Phone &p) { return gtap::read(apdu, ask, &p, r); }
static Bytes body(const char *h) { Bytes b = hex(h); b.resize(b.size() - 2); return b; }

int main() {
  // A whole tap, in two parts: what goes to the server is exactly what the phone said.
  Phone ok{{hex(SELECTED), hex(NEGOTIATED), hex(PART1), hex(PART2)}, true, {}, {}};
  CHECK(run(ok) == gtap::READ);
  CHECK(ok.asked == body(SELECTED));
  CHECK(Bytes(r.neg, r.neg + r.negLen) == body(NEGOTIATED));
  Bytes both = body(PART1);
  const Bytes two = body(PART2);
  both.insert(both.end(), two.begin(), two.end());
  CHECK(Bytes(r.data, r.data + r.dataLen) == both);
  CHECK(ok.heard.size() == 4);
  CHECK(ok.heard[0] == hex("00a4040009a000000476d000011100"));
  CHECK(ok.heard[1] == hex(NEG));
  CHECK(ok.heard[2][SEQ] == 2);  // one after the phone's 1
  CHECK(ok.heard[3] == hex("90c0000000"));
  // Every command fits one PN532 frame (pn532.h apdu(): 250 bytes).
  for (const Bytes &c : ok.heard) CHECK(c.size() <= 250);

  Phone bank{{hex("6a82")}, true, {}, {}};
  CHECK(run(bank) == gtap::NOT_GOOGLE && bank.asked.empty());
  Phone shortAnswer{{hex("00000001d4039000")}, true, {}, {}};
  CHECK(run(shortAnswer) == gtap::NOT_GOOGLE);
  Phone alone{{hex(SELECTED)}, false, {}, {}};
  CHECK(run(alone) == gtap::NO_SERVER && alone.heard.size() == 1);
  Phone key{{hex(SELECTED), hex("9500")}, true, {}, {}};
  CHECK(run(key) == gtap::REFUSED && r.sw == 0x9500);
  Phone locked{{hex(SELECTED), hex("9302")}, true, {}, {}};
  CHECK(run(locked) == gtap::CHOOSE);
  Phone choose{{hex(SELECTED), hex(NEGOTIATED), hex("9302")}, true, {}, {}};
  CHECK(run(choose) == gtap::CHOOSE);
  Phone none{{hex(SELECTED), hex(NEGOTIATED), hex("9001")}, true, {}, {}};
  CHECK(run(none) == gtap::NO_CARD);
  Phone away{{}, true, {}, {}};
  CHECK(run(away) == gtap::FAILED);
  for (size_t n = 1; n < 4; n++) {
    Phone gone{{hex(SELECTED), hex(NEGOTIATED), hex(PART1), hex(PART2)}, true, {}, {}};
    gone.answers.resize(n);
    CHECK(run(gone) == gtap::FAILED);
  }

  // Cut short anywhere, or never ending: refused, never read or written beyond.
  const Bytes neg = body(NEGOTIATED);
  for (size_t n = 0; n < neg.size(); n++) {
    Bytes cut(neg.begin(), neg.begin() + n);
    cut.push_back(0x90);
    cut.push_back(0x00);
    Phone p{{hex(SELECTED), cut, hex(PART1), hex(PART2)}, true, {}, {}};
    run(p);
  }
  Bytes big(250, 0x55);
  big.push_back(0x91);
  big.push_back(0x00);
  Phone endless{{hex(SELECTED), hex(NEGOTIATED)}, true, {}, {}};
  for (int i = 0; i < 40; i++) endless.answers.push_back(big);
  CHECK(run(endless) == gtap::FAILED);

  size_t l = 0;
  const Bytes id = hex("d90103026e54026578");  // a text record named by its id, as older wallets send
  CHECK(gtap::record(id.data(), id.size(), "nT", l) == nullptr);
  if (bad) printf("%d failed\n", bad);
  else puts("smart tap: all passed");
  return bad ? 1 : 0;
}
