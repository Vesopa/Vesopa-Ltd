// Is an update genuine and newer (ota_sign.h), on a computer:
//   g++ -std=c++17 -Wall -Werror -I firmware/vesopa_reader test/ota_test.cpp -lmbedcrypto -o /tmp/ota_test && /tmp/ota_test
#include "ota_sign.h"

#include <cstdio>
#include <string>

static int bad = 0;
#define CHECK(x) do { if (!(x)) { bad++; printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

int main() {
  CHECK(ota::newer("0.10.0", "0.9.2"));
  CHECK(ota::newer("1.0.0", "0.99.99"));
  CHECK(ota::newer("0.10.1", "0.10.0"));
  CHECK(!ota::newer("0.10.0", "0.10.0"));
  CHECK(!ota::newer("0.9.9", "0.10.0"));
  for (const char *v : {"", "1", "1.2", "1.2.3.4", "1.2.x", "-1.2.3", "1.2.3 ", "99999.0.0"}) CHECK(!ota::newer(v, "0.0.1"));

  // Signed with Vesopa's release key, for a version older than any reader: of no use but this test.
  const std::string sha(64, '0');
  const char *sig = "MEUCICGIF/JRNGwbgMcwVq8zIoBmm4LEYUW80BHaNP99hYwqAiEAzVTcOE0bJubT2yalvrMcgmInCL6bSVOGGf/Vf6YBPxo=";
  CHECK(ota::genuine("0.0.1", 1, sha.c_str(), sig));
  // Anything changed: refused.
  CHECK(!ota::genuine("0.0.2", 1, sha.c_str(), sig));
  CHECK(!ota::genuine("0.0.1", 2, sha.c_str(), sig));
  CHECK(!ota::genuine("0.0.1", 1, (std::string(63, '0') + "1").c_str(), sig));
  CHECK(!ota::genuine("0.0.1", 1, std::string(63, '0').c_str(), sig));
  CHECK(!ota::genuine("0.0.1", 1, sha.c_str(), ""));
  CHECK(!ota::genuine("0.0.1", 1, sha.c_str(), "not base64!"));
  CHECK(!ota::genuine("0.0.1", 1, sha.c_str(), std::string(400, 'A').c_str()));
  // A good signature from someone else's key: refused.
  CHECK(!ota::genuine("0.0.1", 1, sha.c_str(), "MEQCIHcBh+isWVb7CbqMUAnQdQmciVfWCUpXkh89ZZPPesJ5AiAIaf7BObTkzbVpeBf3VFfIJSMy7bUC6Dn4crWPbvlocw=="));
  // The key in short, as admin.vesopa.com shows it (vesopa_server/src/reader_admin.js keyView).
  char fp[17];
  CHECK(ota::fingerprint(fp) && !strcmp(fp, "ef8005fc8ce39328"));

  if (bad) printf("%d failed\n", bad);
  else puts("ota: all passed");
  return bad ? 1 : 0;
}
