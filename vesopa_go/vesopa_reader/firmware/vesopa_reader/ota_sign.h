// Is a firmware update genuine, and newer? (0.10.0, updates over Wi-Fi.)
//
// Vesopa signs each release with a key kept off the server and out of the repository
// (tool/release_firmware.py). The signature covers the version, the size and the SHA-256 of the
// file: the reader checks it before it downloads anything, and the file against the SHA-256 before
// it is allowed to start. So neither the server nor anyone on the network can give a reader
// firmware Vesopa did not sign, and an older signed one is refused.
//
// Only mbedTLS and the C library here, so test/ota_test.cpp runs it on a computer.
#pragma once

#include <ctype.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "mbedtls/base64.h"
#include "mbedtls/md.h"
#include "mbedtls/pk.h"

namespace ota {

// The same key as vesopa_server/src/reader_firmware.js (its test checks that they match).
static const char PUBLIC_KEY[] =
    "-----BEGIN PUBLIC KEY-----\n"
    "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEUC+ZCrzMB66/uAXH4osINMphmDnn\n"
    "7OLglaI47d47neIt4uA6aV/CsrM1H95HOt1ZhXWbovuR0IePPy70X22dCQ==\n"
    "-----END PUBLIC KEY-----\n";

// "1.2.3" into three numbers. False for anything else.
inline bool parseVersion(const char *s, unsigned out[3]) {
  for (int i = 0; i < 3; i++) {
    if (!isdigit((unsigned char)*s)) return false;
    unsigned n = 0;
    int digits = 0;
    while (isdigit((unsigned char)*s)) {
      if (++digits > 4) return false;
      n = n * 10 + (unsigned)(*s++ - '0');
    }
    out[i] = n;
    if (i < 2 && *s++ != '.') return false;
  }
  return *s == 0;
}

// Is version a newer than version b? False when either is not a version.
inline bool newer(const char *a, const char *b) {
  unsigned x[3], y[3];
  if (!parseVersion(a, x) || !parseVersion(b, y)) return false;
  for (int i = 0; i < 3; i++) if (x[i] != y[i]) return x[i] > y[i];
  return false;
}

inline bool hex64(const char *s) {
  for (int i = 0; i < 64; i++) if (!isdigit((unsigned char)s[i]) && !(s[i] >= 'a' && s[i] <= 'f')) return false;
  return s[64] == 0;
}

// sha256: 64 lower-case hex characters. sig: base64 of a DER ECDSA P-256 signature.
inline bool genuine(const char *version, uint32_t size, const char *sha256, const char *sig, const char *key = PUBLIC_KEY) {
  unsigned v[3];
  if (!parseVersion(version, v) || !hex64(sha256)) return false;
  char text[160];
  const int n = snprintf(text, sizeof(text), "vesopa-reader-fw-v1|%s|%lu|%s", version, (unsigned long)size, sha256);
  if (n <= 0 || n >= (int)sizeof(text)) return false;
  unsigned char der[80];
  size_t derLen = 0;
  if (mbedtls_base64_decode(der, sizeof(der), &derLen, (const unsigned char *)sig, strlen(sig)) || !derLen) return false;
  unsigned char hash[32];
  if (mbedtls_md(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), (const unsigned char *)text, (size_t)n, hash)) return false;
  mbedtls_pk_context pk;
  mbedtls_pk_init(&pk);
  const bool ok = mbedtls_pk_parse_public_key(&pk, (const unsigned char *)key, strlen(key) + 1) == 0 &&
                  mbedtls_pk_verify(&pk, MBEDTLS_MD_SHA256, hash, sizeof(hash), der, derLen) == 0;
  mbedtls_pk_free(&pk);
  return ok;
}

// The key above in short: the start of the SHA-256 of its bytes, as admin.vesopa.com shows it (0.12.0).
inline bool fingerprint(char out[17], const char *key = PUBLIC_KEY) {
  char body[200];
  size_t n = 0;
  const char *p = strchr(key, '\n');
  for (p = p ? p + 1 : key; *p && *p != '-'; p++) if (*p != '\n' && n < sizeof(body) - 1) body[n++] = *p;
  unsigned char der[128], hash[32];
  size_t derLen = 0;
  out[0] = 0;
  if (mbedtls_base64_decode(der, sizeof(der), &derLen, (const unsigned char *)body, n) || !derLen) return false;
  if (mbedtls_md(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), der, derLen, hash)) return false;
  for (int i = 0; i < 8; i++) snprintf(out + i * 2, 3, "%02x", hash[i]);
  return true;
}

}  // namespace ota
