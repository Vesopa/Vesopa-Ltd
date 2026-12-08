// The reader's live link to the Vesopa server: a small WebSocket client (RFC 6455) over TLS
// (owner, 2026-12-08: "ultra fast communication and must use the secure layer and encryption").
//
// One connection, kept open: the server pushes a job the moment Go or the back office makes it,
// and results and log lines go back up the same connection, with no new TLS handshake per
// request (about 1-2 s each on the ESP32). The server is checked against the same Let's Encrypt
// roots as every other call (certs.h); the token goes in the upgrade's Authorization header.
//
// Text frames, ping/pong and close only: the server never fragments its small JSON messages.
// Frames from the reader are masked, as the RFC requires of a client.
#pragma once

#include <Arduino.h>
#include <WiFiClientSecure.h>
#include <esp_random.h>

#include "mbedtls/base64.h"
#include "mbedtls/sha1.h"

class WsLink {
 public:
  typedef void (*TextHandler)(const char *text, size_t len);

  static const size_t MAX_FRAME = 16 * 1024;  // the server's own limit

  void setCACert(const char *roots) { tls_.setCACert(roots); }
  bool connected() { return open_ && tls_.connected(); }
  int lastStatus() const { return status_; }
  uint32_t lastHeard() const { return heard_; }

  // Opens wss://host:port/path. False, with lastStatus() the HTTP status (or -1), if it did not.
  bool connect(const String &host, uint16_t port, const String &path, const String &bearer) {
    close();
    status_ = -1;
    if (!tls_.connect(host.c_str(), port)) return false;

    uint8_t nonce[16];
    esp_fill_random(nonce, sizeof(nonce));
    char key[32];
    size_t keyLen = 0;
    mbedtls_base64_encode((unsigned char *)key, sizeof(key) - 1, &keyLen, nonce, sizeof(nonce));
    key[keyLen] = 0;

    String req;
    req.reserve(320 + bearer.length());
    req += "GET " + path + " HTTP/1.1\r\n";
    req += "Host: " + host + "\r\n";
    req += "Upgrade: websocket\r\nConnection: Upgrade\r\n";
    req += "Sec-WebSocket-Version: 13\r\n";
    req += "Sec-WebSocket-Key: " + String(key) + "\r\n";
    req += "Authorization: Bearer " + bearer + "\r\n\r\n";
    if (tls_.print(req) != req.length()) { tls_.stop(); return false; }

    String line = readLine(8000);
    // "HTTP/1.1 101 Switching Protocols"
    const int sp = line.indexOf(' ');
    status_ = sp > 0 ? line.substring(sp + 1, sp + 4).toInt() : -1;
    String accept;
    for (;;) {
      String h = readLine(4000);
      if (!h.length()) break;  // end of headers (or a timeout)
      String lower = h;
      lower.toLowerCase();
      if (lower.startsWith("sec-websocket-accept:")) { accept = h.substring(21); accept.trim(); }
    }
    if (status_ != 101 || accept != expectedAccept(key)) { tls_.stop(); return false; }
    open_ = true;
    heard_ = millis();
    return true;
  }

  bool sendText(const String &s) { return frame(0x1, (const uint8_t *)s.c_str(), s.length()); }

  // Reads whatever frames have arrived; text goes to onText. Answers pings, honours a close.
  void poll(TextHandler onText) {
    while (open_ && tls_.available() >= 2) {
      uint8_t h[2];
      if (!readExact(h, 2, 2000)) return drop();
      const uint8_t op = h[0] & 0x0F;
      const bool masked = h[1] & 0x80;
      uint64_t len = h[1] & 0x7F;
      if (len == 126) {
        uint8_t e[2];
        if (!readExact(e, 2, 2000)) return drop();
        len = ((uint16_t)e[0] << 8) | e[1];
      } else if (len == 127) {
        uint8_t e[8];
        if (!readExact(e, 8, 2000)) return drop();
        len = 0;
        for (int i = 0; i < 8; i++) len = (len << 8) | e[i];
      }
      if (len > MAX_FRAME) return drop();
      uint8_t mask[4] = {0, 0, 0, 0};
      if (masked && !readExact(mask, 4, 2000)) return drop();
      uint8_t *data = (uint8_t *)malloc((size_t)len + 1);
      if (!data) return drop();
      if (len && !readExact(data, (size_t)len, 4000)) { free(data); return drop(); }
      if (masked) for (size_t i = 0; i < len; i++) data[i] ^= mask[i & 3];
      data[len] = 0;
      heard_ = millis();
      if (op == 0x1 && onText) onText((const char *)data, (size_t)len);
      else if (op == 0x9) frame(0xA, data, (size_t)len);  // ping -> pong
      else if (op == 0x8) { frame(0x8, data, len >= 2 ? 2 : 0); free(data); return drop(); }
      free(data);
    }
    if (open_ && !tls_.connected()) drop();
  }

  void close() {
    if (open_) {
      const uint8_t normal[2] = {0x03, 0xE8};  // 1000
      frame(0x8, normal, 2);
    }
    drop();
  }

 private:
  WiFiClientSecure tls_;
  bool open_ = false;
  int status_ = -1;
  uint32_t heard_ = 0;

  void drop() {
    open_ = false;
    tls_.stop();
  }

  bool frame(uint8_t op, const uint8_t *data, size_t len) {
    if (!tls_.connected()) return false;
    uint8_t head[14];
    size_t n = 0;
    head[n++] = 0x80 | op;  // FIN
    if (len < 126) {
      head[n++] = 0x80 | (uint8_t)len;
    } else if (len <= 0xFFFF) {
      head[n++] = 0x80 | 126;
      head[n++] = (uint8_t)(len >> 8);
      head[n++] = (uint8_t)len;
    } else {
      return false;  // never this big
    }
    uint8_t mask[4];
    esp_fill_random(mask, sizeof(mask));
    memcpy(head + n, mask, 4);
    n += 4;
    uint8_t *buf = (uint8_t *)malloc(n + len);
    if (!buf) return false;
    memcpy(buf, head, n);
    for (size_t i = 0; i < len; i++) buf[n + i] = data[i] ^ mask[i & 3];
    const size_t wrote = tls_.write(buf, n + len);
    free(buf);
    if (wrote != n + len) { drop(); return false; }
    return true;
  }

  bool readExact(uint8_t *out, size_t n, uint32_t timeoutMs) {
    const uint32_t start = millis();
    size_t got = 0;
    while (got < n) {
      const int r = tls_.read(out + got, n - got);
      if (r > 0) { got += r; continue; }
      if (!tls_.connected() || millis() - start > timeoutMs) return false;
      delay(2);
    }
    return true;
  }

  String readLine(uint32_t timeoutMs) {
    String s;
    const uint32_t start = millis();
    while (millis() - start < timeoutMs) {
      const int c = tls_.read();
      if (c < 0) {
        if (!tls_.connected()) break;
        delay(2);
        continue;
      }
      if (c == '\n') break;
      if (c != '\r' && s.length() < 512) s += (char)c;
    }
    return s;
  }

  // base64(SHA-1(key + the RFC's GUID)): what the server must answer.
  static String expectedAccept(const char *key) {
    String s = String(key) + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
    unsigned char sha[20];
    mbedtls_sha1((const unsigned char *)s.c_str(), s.length(), sha);
    unsigned char out[32];
    size_t olen = 0;
    mbedtls_base64_encode(out, sizeof(out) - 1, &olen, sha, sizeof(sha));
    out[olen] = 0;
    return String((const char *)out);
  }
};
