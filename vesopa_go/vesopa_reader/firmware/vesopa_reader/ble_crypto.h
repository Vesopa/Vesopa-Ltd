// Encryption for the Bluetooth set-up (firmware 0.5.0). Before it, the Wi-Fi password and the
// pairing key crossed Bluetooth as plain JSON; now every set-up message that carries a secret
// (wifi, pair, forget) is sealed with AES-256-GCM under a key made fresh for each Bluetooth
// connection with X25519.
//
//   reader:  a new X25519 key pair for every connection; its public key is "pk" in INFO
//   Go:      {"op":"hello","pk": base64(Go's X25519 public key, 32 bytes)}   (plain)
//   key    = HMAC-SHA256(X25519 shared secret, "vesopa-reader-ble-v1" | reader pk | Go pk)
//   then:    {"op":"sealed","n": base64(12-byte nonce),"c": base64(ciphertext + 16-byte tag)}
//            aad "vesopa-ble:<reader id>", inside: one set-up message with "seq" (1, 2, 3, ...)
//
// The key lives only as long as the connection, so a message recorded from one connection is no
// use in another, and "seq" must go up, so it cannot be replayed within one either. Someone
// listening to the Bluetooth sees only the two public keys. The reader has no screen to show a
// code on, so this does not stop an active attacker sitting between the two during set-up (as
// with Bluetooth's own "Just Works" pairing); the set-up takes a minute, close to the reader.
// lib/reader/reader_ble_crypto.dart in Vesopa Go is the other side.
#pragma once

#include <Arduino.h>
#include <esp_random.h>

#include "mbedtls/base64.h"
#include "mbedtls/ecdh.h"
#include "mbedtls/gcm.h"
#include "mbedtls/md.h"

namespace blesec {

static const char *KDF_LABEL = "vesopa-reader-ble-v1";
static const size_t KEY = 32, NONCE = 12, TAG = 16, MAX_PLAIN = 1024;

static uint8_t priv[KEY], pub[KEY], key[KEY], peer[KEY];
static bool haveKeys = false, haveSession = false;
static uint32_t lastSeq = 0;

static int rng(void *, unsigned char *out, size_t len) {
  esp_fill_random(out, len);
  return 0;
}

// X25519: out = scalar * point (both 32 bytes, little-endian as in RFC 7748). point null: the
// base point, i.e. the public key.
static bool x25519(const uint8_t *scalar, const uint8_t *point, uint8_t *out) {
  mbedtls_ecp_group grp;
  mbedtls_mpi d;
  mbedtls_ecp_point P, R;
  mbedtls_ecp_group_init(&grp);
  mbedtls_mpi_init(&d);
  mbedtls_ecp_point_init(&P);
  mbedtls_ecp_point_init(&R);
  bool ok = mbedtls_ecp_group_load(&grp, MBEDTLS_ECP_DP_CURVE25519) == 0 &&
            mbedtls_mpi_read_binary_le(&d, scalar, KEY) == 0;
  if (ok) {
    // RFC 7748 clamping (mbedtls checks the scalar is clamped).
    mbedtls_mpi_set_bit(&d, 0, 0);
    mbedtls_mpi_set_bit(&d, 1, 0);
    mbedtls_mpi_set_bit(&d, 2, 0);
    mbedtls_mpi_set_bit(&d, 255, 0);
    mbedtls_mpi_set_bit(&d, 254, 1);
  }
  if (ok && point) {
    ok = mbedtls_ecp_point_read_binary(&grp, &P, point, KEY) == 0 &&
         mbedtls_ecp_mul(&grp, &R, &d, &P, rng, nullptr) == 0;
  } else if (ok) {
    ok = mbedtls_ecp_mul(&grp, &R, &d, &grp.G, rng, nullptr) == 0;
  }
  size_t olen = 0;
  if (ok) ok = mbedtls_ecp_point_write_binary(&grp, &R, MBEDTLS_ECP_PF_UNCOMPRESSED, &olen, out, KEY) == 0 && olen == KEY;
  mbedtls_ecp_point_free(&R);
  mbedtls_ecp_point_free(&P);
  mbedtls_mpi_free(&d);
  mbedtls_ecp_group_free(&grp);
  return ok;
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

static int unb64(const String &s, uint8_t *out, size_t cap) {
  size_t olen = 0;
  if (mbedtls_base64_decode(out, cap, &olen, (const unsigned char *)s.c_str(), s.length()) != 0) return -1;
  return (int)olen;
}

// A new key pair for a new Bluetooth connection; any earlier session key is forgotten.
static void newConnection() {
  memset(key, 0, sizeof(key));
  haveSession = false;
  lastSeq = 0;
  esp_fill_random(priv, sizeof(priv));
  haveKeys = x25519(priv, nullptr, pub);
}

static void endConnection() {
  memset(key, 0, sizeof(key));
  memset(priv, 0, sizeof(priv));
  haveSession = haveKeys = false;
  lastSeq = 0;
}

// The reader's public key for INFO ("" until there is one).
static String publicKey() { return haveKeys ? b64(pub, KEY) : String(); }

// Go's hello: derives this connection's key. False if Go's key is not a 32-byte X25519 key.
static bool hello(const String &goPkB64) {
  uint8_t goPk[KEY], shared[KEY];
  if (!haveKeys || unb64(goPkB64, goPk, sizeof(goPk)) != (int)KEY) return false;
  if (!x25519(priv, goPk, shared)) return false;
  uint8_t zero = 0;
  for (size_t i = 0; i < KEY; i++) zero |= shared[i];
  if (!zero) return false;  // a low-order point from Go: refuse
  const size_t labelLen = strlen(KDF_LABEL);
  uint8_t info[64 + 32];
  memcpy(info, KDF_LABEL, labelLen);
  memcpy(info + labelLen, pub, KEY);
  memcpy(info + labelLen + KEY, goPk, KEY);
  const mbedtls_md_info_t *md = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  haveSession = mbedtls_md_hmac(md, shared, KEY, info, labelLen + 2 * KEY, key) == 0;
  memset(shared, 0, sizeof(shared));
  memcpy(peer, goPk, KEY);
  lastSeq = 0;
  return haveSession;
}

static bool ready() { return haveSession; }

// Opens a sealed set-up message. False if it is not sealed with this connection's key for this
// reader. plain gets the JSON inside; the caller then checks its "seq" with acceptSeq().
static bool open(const String &readerId, const String &nB64, const String &cB64, String &plain) {
  if (!haveSession) return false;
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
      const String aad = "vesopa-ble:" + readerId;
      mbedtls_gcm_context g;
      mbedtls_gcm_init(&g);
      if (mbedtls_gcm_setkey(&g, MBEDTLS_CIPHER_ID_AES, key, 256) == 0 &&
          mbedtls_gcm_auth_decrypt(&g, len, nonce, NONCE, (const unsigned char *)aad.c_str(), aad.length(),
                                   ct + len, TAG, ct, pt) == 0) {
        pt[len] = 0;
        plain = String((const char *)pt);
        memset(pt, 0, len);
        ok = true;
      }
      mbedtls_gcm_free(&g);
    }
  }
  free(ct);
  free(pt);
  return ok;
}

// A reader already paired to a Go device takes set-up only from that device (0.6.0): it proves it
// holds the pairing key with proof = base64 HMAC-SHA256(pairing key, "vesopa-reader-ble-auth" |
// reader pk | Go pk). The key itself never crosses, and a proof made for one connection (one pair of
// public keys) is no use on another, nor through someone relaying between two connections.
static bool proofOk(const String &pairingKey, const String &proofB64) {
  if (!haveSession || !pairingKey.length()) return false;
  uint8_t got[KEY], want[KEY], msg[64 + 2 * KEY];
  if (unb64(proofB64, got, sizeof(got)) != (int)KEY) return false;
  static const char *AUTH = "vesopa-reader-ble-auth";
  const size_t l = strlen(AUTH);
  memcpy(msg, AUTH, l);
  memcpy(msg + l, pub, KEY);
  memcpy(msg + l + KEY, peer, KEY);
  const mbedtls_md_info_t *md = mbedtls_md_info_from_type(MBEDTLS_MD_SHA256);
  if (mbedtls_md_hmac(md, (const unsigned char *)pairingKey.c_str(), pairingKey.length(), msg, l + 2 * KEY, want) != 0) return false;
  uint8_t diff = 0;
  for (size_t i = 0; i < KEY; i++) diff |= got[i] ^ want[i];
  return diff == 0;
}

// The message's seq must be above the last one taken on this connection.
static bool acceptSeq(uint32_t seq) {
  if (seq <= lastSeq) return false;
  lastSeq = seq;
  return true;
}

}  // namespace blesec
