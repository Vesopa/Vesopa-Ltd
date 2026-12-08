// The Vesopa Reader's EMV reading (firmware/vesopa_reader/emv.h) against
// recorded replies from made-up test cards. Run on a computer:
//   g++ -std=c++17 -Wall -Werror -I firmware/vesopa_reader test/emv_test.cpp -o /tmp/emv_test && /tmp/emv_test
#include <cstdio>
#include <cstdlib>
#include <map>
#include <string>
#include <vector>

#include "emv.h"

typedef std::vector<uint8_t> Bytes;

static Bytes hex(const char *s) {
  Bytes b;
  int hi = -1;
  for (; *s; s++) {
    int v;
    if (*s >= '0' && *s <= '9') v = *s - '0';
    else if (*s >= 'A' && *s <= 'F') v = *s - 'A' + 10;
    else continue;
    if (hi < 0) hi = v;
    else { b.push_back((uint8_t)(hi << 4 | v)); hi = -1; }
  }
  return b;
}

static Bytes text(const char *s) { return Bytes(s, s + strlen(s)); }

static Bytes tlv(const char *tag, const Bytes &v) {
  Bytes b = hex(tag);
  if (v.size() > 127) b.push_back(0x81);
  b.push_back((uint8_t)v.size());
  b.insert(b.end(), v.begin(), v.end());
  return b;
}
static Bytes cat(std::initializer_list<Bytes> l) {
  Bytes b;
  for (auto &x : l) b.insert(b.end(), x.begin(), x.end());
  return b;
}
static Bytes ok(const Bytes &b) { return cat({b, hex("9000")}); }

// A card: replies by the first bytes of the command.
struct FakeCard {
  std::vector<std::pair<Bytes, Bytes>> replies;
  std::vector<Bytes> sent;
};

static int fakeApdu(void *ctx, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap) {
  FakeCard *c = (FakeCard *)ctx;
  Bytes got(cmd, cmd + len);
  c->sent.push_back(got);
  for (auto &r : c->replies) {
    if (got.size() >= r.first.size() && std::equal(r.first.begin(), r.first.end(), got.begin())) {
      if (r.second.size() > cap) return -1;
      memcpy(out, r.second.data(), r.second.size());
      return (int)r.second.size();
    }
  }
  out[0] = 0x6A; out[1] = 0x82;
  return 2;
}

static int failures = 0;
#define CHECK(cond) do { if (!(cond)) { printf("FAIL %s:%d %s\n", __FILE__, __LINE__, #cond); failures++; } } while (0)

static Bytes ppse(const char *aid, const char *label) {
  return ok(tlv("6F", cat({tlv("84", text("2PAY.SYS.DDF01")),
                            tlv("A5", tlv("BF0C", tlv("61", cat({tlv("4F", hex(aid)), tlv("50", text(label)), tlv("87", hex("01"))}))))})));
}

static const uint8_t UN[4] = {1, 2, 3, 4};
static const uint8_t DATE[3] = {0x26, 0x12, 0x07};

int main() {
  {  // A Visa phone (Apple Pay): everything in the GPO reply, format 2.
    FakeCard c;
    c.replies = {
        {hex("00A404000E"), ppse("A0000000031010", "VISA DEBIT")},
        {hex("00A4040007A0000000031010"), ok(tlv("6F", cat({tlv("84", hex("A0000000031010")),
                                                           tlv("A5", tlv("9F38", hex("9F66049F02069F37045F2A029A03")))})))},
        {hex("80A8"), ok(tlv("77", cat({tlv("82", hex("2000")), tlv("57", hex("4761739001010119D29122011143804489F")),
                                       tlv("9F6E", hex("23880000"))})))},
    };
    emv::Card card = emv::read(fakeApdu, &c, 250, UN, DATE);
    CHECK(card.ok);
    CHECK(std::string(card.scheme) == "visa");
    CHECK(std::string(card.last4) == "0119");
    CHECK(std::string(card.expiry) == "12/29");
    CHECK(std::string(card.label) == "VISA DEBIT");
    CHECK(card.wallet);
    // The GPO carried the amount (2.50) and GBP.
    const Bytes &gpo = c.sent[2];
    CHECK(gpo[5] == 0x83 && gpo[6] == 4 + 6 + 4 + 2 + 3);
    CHECK(gpo[7] == 0xB6);
    CHECK(gpo[11] == 0 && gpo[15] == 0x02 && gpo[16] == 0x50);
    CHECK(gpo[21] == 0x08 && gpo[22] == 0x26);
  }
  {  // A Mastercard plastic card: the number in a record named by the AFL.
    FakeCard c;
    c.replies = {
        {hex("00A404000E"), ppse("A0000000041010", "MASTERCARD")},
        {hex("00A4040007A0000000041010"), ok(tlv("6F", tlv("84", hex("A0000000041010"))))},
        {hex("80A8000002830000"), ok(tlv("77", cat({tlv("82", hex("1980")), tlv("94", hex("08010100"))})))},
        {hex("00B2010C"), ok(tlv("70", cat({tlv("5A", hex("5413330089010434")), tlv("5F24", hex("281231"))})))},
    };
    emv::Card card = emv::read(fakeApdu, &c, 100, UN, DATE);
    CHECK(card.ok);
    CHECK(std::string(card.scheme) == "mastercard");
    CHECK(std::string(card.last4) == "0434");
    CHECK(std::string(card.expiry) == "12/28");
    CHECK(!card.wallet);
  }
  {  // A locked phone: told to unlock and tap again.
    FakeCard c;
    c.replies = {
        {hex("00A404000E"), ppse("A0000000031010", "VISA")},
        {hex("00A4040007"), ok(tlv("6F", tlv("84", hex("A0000000031010"))))},
        {hex("80A8"), hex("6984")},
    };
    emv::Card card = emv::read(fakeApdu, &c, 100, UN, DATE);
    CHECK(!card.ok);
    CHECK(std::string(card.error).find("Unlock") == 0);
  }
  {  // Not a payment card.
    FakeCard c;
    emv::Card card = emv::read(fakeApdu, &c, 100, UN, DATE);
    CHECK(!card.ok);
    CHECK(std::string(card.error) == "Not a payment card");
  }
  {  // Maestro by its PIX; a bad length does not run past the data.
    char s[12];
    emv::schemeOf(hex("A0000000043060").data(), 7, s);
    CHECK(std::string(s) == "maestro");
    Bytes bad = hex("5A20");
    emv::Tlv t;
    CHECK(!emv::find(bad.data(), bad.size(), 0x5A, t));
  }
  if (failures) { printf("%d failed\n", failures); return 1; }
  printf("emv: all passed\n");
  return 0;
}
