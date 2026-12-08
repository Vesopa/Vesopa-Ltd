// Encryption for the venue's Wi-Fi (owner, 2026-12-08: "must use the secure layer and encryption
// for card transactions"). Vesopa Go and its reader talk straight to each other on port 8787;
// every request and answer there is sealed with AES-256-GCM.
//
//   key      = HMAC-SHA256(pairing key, "vesopa-reader-lan-v1")    32 bytes, never sent
//   envelope = {"n": base64(12-byte random nonce), "c": base64(ciphertext + 16-byte tag)}
//   request  aad = "vesopa-req:<reader id>"
//   answer   aad = "vesopa-res:<reader id>:<the request's n>"     (an answer fits one request only)
//
// A request carries "ts" (Unix ms): once the reader has the time it refuses anything more than
// two minutes off, and it refuses a nonce it has seen lately. Holding the key is the only way to
// make a request it accepts, so the pairing key itself no longer travels on the Wi-Fi.
// lib/reader/reader_lan_crypto.dart in Vesopa Go is the other side.
#pragma once

#include <Arduino.h>
#include <esp_random.h>
#include <time.h>

#include "mbedtls/base64.h"
#include "mbedtls/gcm.h"
#include "mbedtls/md.h"

namespace lan {

static const char *KDF_LABEL = "vesopa-reader-lan-v1";
static const size_t NONCE = 12, TAG = 16, MAX_PLAIN = 2048;

static uint8_t key[32];
static bool haveKey = false;

// Derives the key from the pairing key Go gave over Bluetooth. Empty: no key.
static void setPairingKey(const String &pairingKey) {
  haveKey = false;
  if (!pairingKey.length()) return;
  const mbedtls_md_info_t *md = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  if (mbedtls_md_hmac(md, (const unsigned char *)pairingKey.c_str(), pairingKey.length(),
                      (const unsigned char *)KDF_LABEL, strlen(KDF_LABEL), key) == 0) {
    haveKey = true;
  }
}

static String b64(const uint8_t *data, size_t len) {
  size_t olen = 0;
  mbedtls_base64_encode(nullptr, 0, &olen, data, len);
  String out;
  char *buf = (char *)malloc(olen + 1);
  if (!buf) return out;
  if (mbedtls_base64_encode((unsigned char *)buf, olen + 1, &olen, data, len) == 0) {
    buf[olen] = 0;
    out = buf;
  }
  free(buf);
  return out;
}

// Decodes into out (at most cap bytes). -1 if it is not base64 or too long.
static int unb64(const String &s, uint8_t *out, size_t cap) {
  size_t olen = 0;
  if (mbedtls_base64_decode(out, cap, &olen, (const unsigned char *)s.c_str(), s.length()) != 0) return -1;
  return (int)olen;
}

// Nonces seen lately: a replayed request is refused.
static uint8_t seen[32][NONCE];
static size_t seenNext = 0, seenCount = 0;
static bool seenBefore(const uint8_t *n) {
  for (size_t i = 0; i < seenCount; i++) if (memcmp(seen[i], n, NONCE) == 0) return true;
  memcpy(seen[seenNext], n, NONCE);
  seenNext = (seenNext + 1) % 32;
  if (seenCount < 32) seenCount++;
  return false;
}

// Opens a request. nB64/cB64: the envelope's n and c. False if it is not sealed with this key
// for this reader, or is a replay.
static bool open(const String &readerId, const String &nB64, const String &cB64, String &plain) {
  if (!haveKey) return false;
  uint8_t nonce[NONCE];
  if (unb64(nB64, nonce, sizeof(nonce)) != (int)NONCE) return false;
  const size_t cap = MAX_PLAIN + TAG;
  uint8_t *ct = (uint8_t *)malloc(cap);
  uint8_t *pt = (uint8_t *)malloc(MAX_PLAIN + 1);
  bool ok = false;
  if (ct && pt) {
    const int n = unb64(cB64, ct, cap);
    if (n > (int)TAG) {
      const size_t len = n - TAG;
      const String aad = "vesopa-req:" + readerId;
      mbedtls_gcm_context g;
      mbedtls_gcm_init(&g);
      if (mbedtls_gcm_setkey(&g, MBEDTLS_CIPHER_ID_AES, key, 256) == 0 &&
          mbedtls_gcm_auth_decrypt(&g, len, nonce, NONCE, (const unsigned char *)aad.c_str(), aad.length(),
                                   ct + len, TAG, ct, pt) == 0) {
        pt[len] = 0;
        plain = String((const char *)pt);
        ok = !seenBefore(nonce);
      }
      mbedtls_gcm_free(&g);
    }
  }
  free(ct);
  free(pt);
  return ok;
}

// Is a request's time ("ts", Unix ms) believable? Always yes until the reader has the time.
static bool fresh(double tsMs) {
  const time_t now = time(nullptr);
  if (now < 1700000000) return true;  // no time from the network yet: the nonce check still holds
  const double d = tsMs / 1000.0 - (double)now;
  return d > -120 && d < 120;
}

// Seals an answer to the request whose nonce was reqNonceB64: {"n":..,"c":..}.
static String seal(const String &readerId, const String &reqNonceB64, const String &plain) {
  if (!haveKey || plain.length() > MAX_PLAIN) return "";
  uint8_t nonce[NONCE];
  esp_fill_random(nonce, sizeof(nonce));
  const size_t len = plain.length();
  uint8_t *out = (uint8_t *)malloc(len + TAG);
  if (!out) return "";
  const String aad = "vesopa-res:" + readerId + ":" + reqNonceB64;
  mbedtls_gcm_context g;
  mbedtls_gcm_init(&g);
  String env;
  if (mbedtls_gcm_setkey(&g, MBEDTLS_CIPHER_ID_AES, key, 256) == 0 &&
      mbedtls_gcm_crypt_and_tag(&g, MBEDTLS_GCM_ENCRYPT, len, nonce, NONCE, (const unsigned char *)aad.c_str(), aad.length(),
                                (const unsigned char *)plain.c_str(), out, TAG, out + len) == 0) {
    env = "{\"n\":\"" + b64(nonce, NONCE) + "\",\"c\":\"" + b64(out, len + TAG) + "\"}";
  }
  mbedtls_gcm_free(&g);
  free(out);
  return env;
}

}  // namespace lan
