// Vesopa Reader: an ESP32 + PN532 NFC reader for Vesopa Go.
//
// Set up from Vesopa Go over Bluetooth (Settings > Vesopa Reader Connect >
// Add new reader): Go gives it the venue's Wi-Fi and pairs it to that Go
// device. From then on it works over Wi-Fi:
//   - on the venue's own network, Go talks to it directly (this sketch's
//     little server on port 8787, announced by Bonjour as _vesopago._tcp
//     with mode "reader"), and
//   - through the Vesopa server when that does not answer (it asks
//     /api/reader/jobs for work, vesopa_server/src/vesopa_reader.js).
//
// Payments are TESTS: the reader reads a bank card, Apple Pay or Google Pay
// far enough to say the scheme, last four digits and expiry, and answers
// "approved (test)". No money moves; nothing goes to a bank. The whole card
// number never leaves this reader (emv.h).
//
// Board: ESP32 (esp32:esp32:esp32, core 3.x), Partition Scheme "Huge APP".
// Library: ArduinoJson 7. Wiring: README.md.

#include <Arduino.h>
#include <ArduinoJson.h>
#include <BLE2902.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <ESPmDNS.h>
#include <HTTPClient.h>
#include <Preferences.h>
#include <WebServer.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <esp_mac.h>
#include <esp_random.h>
#include <time.h>

#include "certs.h"
#include "emv.h"
#include "pn532.h"

#define FW_VERSION "0.1.0"

static const int PIN_SDA = 22;  // as wired on the bench (the reverse of the usual pins)
static const int PIN_SCL = 21;
static const int PIN_LED = 2;
static const int PIN_BOOT = 0;  // hold 5 seconds: forget the Wi-Fi and the pairing
static const uint16_t LOCAL_PORT = 8787;
static const uint32_t JOB_MS = 60 * 1000;
static const char *DEFAULT_SERVER = "https://go.vesopaepos.com";

// Bluetooth set-up service. The UUIDs end in "VESOPA" (56 45 53 4F 50 41).
#define SVC_UUID "6e7a0001-0f6b-4b3e-9a4c-5645534f5041"
#define INFO_UUID "6e7a0002-0f6b-4b3e-9a4c-5645534f5041"
#define CONFIG_UUID "6e7a0003-0f6b-4b3e-9a4c-5645534f5041"
#define NETWORKS_UUID "6e7a0004-0f6b-4b3e-9a4c-5645534f5041"

// ---- What it keeps ----------------------------------------------------------

static Preferences prefs;
static String readerId, readerName, ssid, wifiPass, cloudToken, localKey, server;
static bool pn532Ok = false;
static volatile bool cloudOk = false;
static String wifiState = "none";  // none, connecting, online, failed

// ---- The job in hand ----------------------------------------------------------

enum JobState { IDLE, WAITING, DONE };
struct Job {
  String id, kind, currency;
  uint32_t amount = 0;
  bool fromCloud = false;
  bool reported = false;
  uint32_t started = 0;
  volatile bool cancel = false;
  JobState state = IDLE;
  String prompt;
  String result;  // JSON
};
static Job job;
static SemaphoreHandle_t jobLock;
static uint32_t quietUntil = 0;  // after a read, ignore the same tap for a moment

struct Guard {
  Guard() { xSemaphoreTake(jobLock, portMAX_DELAY); }
  ~Guard() { xSemaphoreGive(jobLock); }
};

static bool startJob(const String &id, const String &kind, uint32_t amount, const String &currency, bool fromCloud) {
  Guard g;
  if (job.state == WAITING) return job.id == id;  // the same job twice is fine
  job.id = id;
  job.kind = kind;
  job.amount = amount;
  job.currency = currency.length() == 3 ? currency : "GBP";
  job.fromCloud = fromCloud;
  job.reported = false;
  job.started = millis();
  job.cancel = false;
  job.prompt = kind == "pay" ? "Tap a card or phone" : "Tap a card";
  job.result = "";
  job.state = WAITING;
  return true;
}

static void finish(const char *status, const char *message, const emv::Card *card, const String &uid) {
  JsonDocument d;
  d["status"] = status;
  d["test"] = true;
  if (message && *message) d["message"] = message;
  if (card && card->ok) {
    JsonObject c = d["card"].to<JsonObject>();
    c["scheme"] = card->scheme;
    c["last4"] = card->last4;
    if (card->expiry[0]) c["expiry"] = card->expiry;
    if (card->label[0]) c["label"] = card->label;
    if (card->wallet) c["wallet"] = true;
  } else if (uid.length()) {
    JsonObject c = d["card"].to<JsonObject>();
    c["scheme"] = "tag";
    c["uid"] = uid;
  }
  String out;
  serializeJson(d, out);
  Guard g;
  job.result = out;
  job.state = DONE;
  job.prompt = "";
  quietUntil = millis() + 2000;
}

// ---- LED ------------------------------------------------------------------------

static uint32_t ledUntil = 0;
static bool ledOn = false;
static void ledTick() {
  bool on;
  if ((int32_t)(ledUntil - millis()) > 0) on = true;  // a result, held for a moment
  else if (job.state == WAITING) on = (millis() / 250) % 2;
  else if (wifiState != "online") on = (millis() / 1000) % 2;
  else on = false;
  if (on != ledOn) { digitalWrite(PIN_LED, on); ledOn = on; }
}

// ---- Reading cards ----------------------------------------------------------------

static int apduFn(void *, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap) { return pn532::apdu(cmd, len, out, cap); }

static String hexOf(const uint8_t *b, size_t n) {
  static const char *H = "0123456789ABCDEF";
  String s;
  for (size_t i = 0; i < n; i++) { s += H[b[i] >> 4]; s += H[b[i] & 0x0F]; }
  return s;
}

static void bcdDate(uint8_t out[3]) {
  struct tm t;
  if (getLocalTime(&t, 10)) {
    const int y = t.tm_year % 100, m = t.tm_mon + 1, d = t.tm_mday;
    out[0] = (y / 10) << 4 | (y % 10);
    out[1] = (m / 10) << 4 | (m % 10);
    out[2] = (d / 10) << 4 | (d % 10);
  } else {
    out[0] = 0x26; out[1] = 0x01; out[2] = 0x01;
  }
}

static void cardTick() {
  if (job.state != WAITING || !pn532Ok) return;
  if (job.cancel) { finish("cancelled", "Cancelled", nullptr, ""); return; }
  if (millis() - job.started > JOB_MS) { finish("timeout", "No card was tapped", nullptr, ""); return; }
  if ((int32_t)(quietUntil - millis()) > 0) return;
  pn532::Target t;
  if (!pn532::find(t)) return;
  const String uid = hexOf(t.uid, t.uidLen);
  if (job.kind == "read") {
    pn532::release();
    finish("read", "", nullptr, uid);
    ledUntil = millis() + 800;
    return;
  }
  if (!t.isoDep()) {
    pn532::release();
    { Guard g; job.prompt = "That is not a bank card or phone. Tap a bank card, Apple Pay or Google Pay."; }
    quietUntil = millis() + 1500;
    return;
  }
  uint8_t un[4];
  esp_fill_random(un, sizeof(un));
  uint8_t date[3];
  bcdDate(date);
  emv::Card card = emv::read(apduFn, nullptr, job.amount, un, date);
  pn532::release();
  if (card.ok) {
    finish("approved", "Approved (test): no money taken", &card, "");
    ledUntil = millis() + 1500;
    Serial.printf("[reader] test payment %s ****%s %s\n", card.scheme, card.last4, card.wallet ? "(phone)" : "");
  } else if (strncmp(card.error, "Unlock", 6) == 0) {
    // The phone showed its card but was not unlocked: wait for the next tap.
    Guard g;
    job.prompt = card.error;
    quietUntil = millis() + 1000;
  } else {
    // Couldn't read it this time: say so and keep waiting.
    Guard g;
    job.prompt = String(card.error) + ". Try again.";
    quietUntil = millis() + 1000;
  }
}

// ---- Local server (the venue's Wi-Fi) ------------------------------------------------

static WebServer web(LOCAL_PORT);

static bool keyed() {
  if (!localKey.length()) return false;
  const String h = web.header("Authorization");
  const String want = "Bearer " + localKey;
  if (h.length() != want.length()) return false;
  uint8_t diff = 0;
  for (size_t i = 0; i < h.length(); i++) diff |= h[i] ^ want[i];
  return diff == 0;
}

static void sendJson(int code, const String &body) {
  web.sendHeader("Cache-Control", "no-store");
  web.send(code, "application/json", body);
}

static String jobJson() {
  JsonDocument d;
  Guard g;
  d["id"] = job.id;
  d["state"] = job.state == WAITING ? "waiting" : job.state == DONE ? "done" : "idle";
  if (job.prompt.length()) d["prompt"] = job.prompt;
  if (job.state == DONE && job.result.length()) d["result"] = serialized(job.result);
  String out;
  serializeJson(d, out);
  return out;
}

static void setupWeb() {
  static const char *headers[] = {"Authorization"};
  web.collectHeaders(headers, 1);
  web.on("/ping", HTTP_GET, [] {
    JsonDocument d;
    d["ok"] = true;
    d["id"] = readerId;
    d["name"] = readerName;
    d["fw"] = FW_VERSION;
    d["mode"] = "reader";
    d["keyed"] = keyed();
    d["busy"] = job.state == WAITING;
    d["pn532"] = pn532Ok;
    String out;
    serializeJson(d, out);
    sendJson(200, out);
  });
  web.on("/job", HTTP_POST, [] {
    if (!keyed()) return sendJson(401, "{\"error\":\"This reader is paired to another Vesopa Go device.\"}");
    JsonDocument d;
    if (deserializeJson(d, web.arg("plain"))) return sendJson(400, "{\"error\":\"Which job?\"}");
    const String id = d["id"] | "", kind = d["kind"] | "";
    const uint32_t amount = d["amount_minor"] | 0;
    if (id.length() < 4 || id.length() > 40 || (kind != "pay" && kind != "read") || (kind == "pay" && amount == 0)) {
      return sendJson(400, "{\"error\":\"Which job?\"}");
    }
    if (!pn532Ok) return sendJson(503, "{\"error\":\"The reader's NFC board is not answering. Check its wiring.\"}");
    if (!startJob(id, kind, amount, d["currency"] | "GBP", false)) return sendJson(409, "{\"error\":\"The reader is busy with another payment.\"}");
    sendJson(200, jobJson());
  });
  web.on("/job", HTTP_GET, [] {
    if (!keyed()) return sendJson(401, "{\"error\":\"Not paired.\"}");
    if (web.arg("id") != job.id) return sendJson(404, "{\"error\":\"No such job.\"}");
    sendJson(200, jobJson());
  });
  web.on("/job/cancel", HTTP_POST, [] {
    if (!keyed()) return sendJson(401, "{\"error\":\"Not paired.\"}");
    if (web.arg("id") == job.id && job.state == WAITING) job.cancel = true;
    sendJson(200, "{\"ok\":true}");
  });
  web.onNotFound([] { sendJson(404, "{\"error\":\"Not here.\"}"); });
  web.begin();
}

// ---- Vesopa server (when the local way does not answer) --------------------------------

static WiFiClientSecure tls;

static int cloudCall(const char *method, const String &path, const String &body, String &reply, uint32_t timeoutMs) {
  HTTPClient http;
  http.setTimeout(timeoutMs);
  http.setConnectTimeout(8000);
  if (!http.begin(tls, server + path)) return -1;
  http.addHeader("Authorization", "Bearer " + cloudToken);
  if (body.length()) http.addHeader("Content-Type", "application/json");
  const int code = http.sendRequest(method, body);
  reply = code > 0 ? http.getString() : "";
  http.end();
  return code;
}

static void cloudTask(void *) {
  tls.setCACert(VESOPA_ROOTS);
  uint32_t lastHello = 0;
  for (;;) {
    if (WiFi.status() != WL_CONNECTED || !cloudToken.length()) { cloudOk = false; delay(2000); continue; }
    String reply;
    if (millis() - lastHello > 10000 || lastHello == 0) {
      JsonDocument d;
      d["fw"] = FW_VERSION;
      d["ip"] = WiFi.localIP().toString();
      d["port"] = LOCAL_PORT;
      String body;
      serializeJson(d, body);
      const int code = cloudCall("POST", "/api/reader/hello", body, reply, 10000);
      cloudOk = code == 200;
      lastHello = millis();
      if (code == 200) {
        JsonDocument r;
        if (!deserializeJson(r, reply)) {
          for (JsonVariant c : r["cancel"].as<JsonArray>()) if (job.id == c.as<String>() && job.state == WAITING) job.cancel = true;
        }
      } else if (code == 401) {
        Serial.println("[reader] the Vesopa server no longer knows this reader: pair it again from Vesopa Go");
      }
    }
    // A cloud job finished: tell the server.
    String doneId, doneBody;
    {
      Guard g;
      if (job.state == DONE && job.fromCloud && !job.reported) { doneId = job.id; doneBody = job.result; }
    }
    if (doneId.length()) {
      const int code = cloudCall("POST", "/api/reader/jobs/" + doneId + "/result", doneBody, reply, 10000);
      if (code == 200 || code == 404 || code == 400) { Guard g; job.reported = true; }
      continue;
    }
    if (job.state == WAITING) { delay(500); continue; }
    // Wait for work.
    const int code = cloudCall("GET", "/api/reader/jobs?wait=15", "", reply, 20000);
    if (code == 200) {
      cloudOk = true;
      JsonDocument r;
      if (!deserializeJson(r, reply) && r["job"].is<JsonObject>()) {
        JsonObject j = r["job"];
        const String id = j["id"] | "";
        if (!startJob(id, j["kind"] | "pay", j["amount_minor"] | 0, j["currency"] | "GBP", true)) {
          String b = "{\"status\":\"error\",\"message\":\"The reader is busy with another payment.\"}";
          cloudCall("POST", "/api/reader/jobs/" + id + "/result", b, reply, 10000);
        }
      }
    } else {
      cloudOk = false;
      delay(3000);
    }
  }
}

// ---- Wi-Fi ------------------------------------------------------------------------------

static void connectWifi() {
  if (!ssid.length()) { wifiState = "none"; return; }
  wifiState = "connecting";
  WiFi.setHostname(("vesopa-reader-" + readerId.substring(3)).c_str());
  WiFi.mode(WIFI_STA);
  WiFi.begin(ssid.c_str(), wifiPass.c_str());
}

static bool mdnsUp = false;
static void startMdns() {
  if (mdnsUp) return;
  String host = "vesopa-reader-" + readerId.substring(3);
  host.toLowerCase();
  if (!MDNS.begin(host.c_str())) return;
  MDNS.addService("vesopago", "tcp", LOCAL_PORT);
  MDNS.addServiceTxt("vesopago", "tcp", "id", readerId.c_str());
  MDNS.addServiceTxt("vesopago", "tcp", "name", readerName.c_str());
  MDNS.addServiceTxt("vesopago", "tcp", "mode", "reader");
  mdnsUp = true;
}

// ---- Bluetooth set-up ---------------------------------------------------------------------

static BLECharacteristic *infoChar, *netChar;
static String bleBuffer;
static volatile bool infoDirty = true;
static volatile bool scanAsked = false;

static String infoJson() {
  JsonDocument d;
  d["id"] = readerId;
  d["name"] = readerName;
  d["fw"] = FW_VERSION;
  d["wifi"] = wifiState;
  d["ssid"] = ssid;
  if (wifiState == "online") d["ip"] = WiFi.localIP().toString();
  d["port"] = LOCAL_PORT;
  d["paired"] = localKey.length() > 0;
  d["pn532"] = pn532Ok;
  d["cloud"] = (bool)cloudOk;
  String out;
  serializeJson(d, out);
  return out;
}

static void save() {
  prefs.putString("ssid", ssid);
  prefs.putString("pass", wifiPass);
  prefs.putString("token", cloudToken);
  prefs.putString("lkey", localKey);
  prefs.putString("name", readerName);
  prefs.putString("server", server);
}

static void handleConfig(const String &msg) {
  JsonDocument d;
  if (deserializeJson(d, msg)) return;
  const String op = d["op"] | "";
  if (op == "scan") { scanAsked = true; return; }
  // Once paired, only the Go device holding the reader's key may change it.
  if (localKey.length() && String(d["auth"] | "") != localKey) {
    Serial.println("[reader] set-up refused: paired to another device (hold BOOT 5 s to reset)");
    infoDirty = true;
    return;
  }
  if (op == "wifi") {
    ssid = d["ssid"] | "";
    wifiPass = d["pass"] | "";
    save();
    WiFi.disconnect();
    connectWifi();
  } else if (op == "pair") {
    cloudToken = d["token"] | "";
    localKey = d["lkey"] | "";
    const String n = d["name"] | "";
    if (n.length()) readerName = n.substring(0, 40);
    const String s = d["server"] | "";
    if (s.startsWith("https://")) server = s;
    save();
    if (mdnsUp) { MDNS.end(); mdnsUp = false; }
  } else if (op == "forget") {
    prefs.clear();
    ESP.restart();
  }
  infoDirty = true;
}

class ConfigCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *c) override {
    auto v = c->getValue();
    bleBuffer += String(v.c_str()).substring(0, v.length());
    if (bleBuffer.length() > 2048) bleBuffer = "";
    int nl;
    while ((nl = bleBuffer.indexOf('\n')) >= 0) {
      const String msg = bleBuffer.substring(0, nl);
      bleBuffer = bleBuffer.substring(nl + 1);
      handleConfig(msg);
    }
  }
};

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer *) override { bleBuffer = ""; infoDirty = true; }
  void onDisconnect(BLEServer *) override { BLEDevice::startAdvertising(); }
};

static void setupBle() {
  BLEDevice::init(("Vesopa Reader " + readerId.substring(readerId.length() - 4)).c_str());
  BLEServer *srv = BLEDevice::createServer();
  srv->setCallbacks(new ServerCallbacks());
  BLEService *svc = srv->createService(SVC_UUID);
  infoChar = svc->createCharacteristic(INFO_UUID, BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY);
  infoChar->addDescriptor(new BLE2902());
  BLECharacteristic *cfg = svc->createCharacteristic(CONFIG_UUID, BLECharacteristic::PROPERTY_WRITE);
  cfg->setCallbacks(new ConfigCallbacks());
  netChar = svc->createCharacteristic(NETWORKS_UUID, BLECharacteristic::PROPERTY_READ);
  netChar->setValue("[]");
  svc->start();
  BLEAdvertising *adv = BLEDevice::getAdvertising();
  adv->addServiceUUID(SVC_UUID);
  adv->setScanResponse(true);
  BLEDevice::startAdvertising();
}

static void bleTick() {
  if (scanAsked) {
    scanAsked = false;
    const int n = WiFi.scanNetworks();
    JsonDocument d;
    JsonArray a = d.to<JsonArray>();
    for (int i = 0; i < n && i < 20; i++) {
      if (!WiFi.SSID(i).length()) continue;
      JsonObject o = a.add<JsonObject>();
      o["ssid"] = WiFi.SSID(i);
      o["rssi"] = WiFi.RSSI(i);
      o["open"] = WiFi.encryptionType(i) == WIFI_AUTH_OPEN;
    }
    WiFi.scanDelete();
    String out;
    serializeJson(d, out);
    netChar->setValue((uint8_t *)out.c_str(), out.length());
    infoDirty = true;
  }
  if (infoDirty) {
    infoDirty = false;
    const String s = infoJson();
    infoChar->setValue((uint8_t *)s.c_str(), s.length());
    infoChar->notify();
  }
}

// ---- Start and loop ---------------------------------------------------------------------------

void setup() {
  Serial.begin(115200);
  pinMode(PIN_LED, OUTPUT);
  pinMode(PIN_BOOT, INPUT_PULLUP);
  jobLock = xSemaphoreCreateMutex();

  uint8_t mac[6];
  esp_read_mac(mac, ESP_MAC_WIFI_STA);
  char id[12];
  snprintf(id, sizeof(id), "VR-%02X%02X%02X", mac[3], mac[4], mac[5]);
  readerId = id;

  prefs.begin("vreader", false);
  ssid = prefs.getString("ssid", "");
  wifiPass = prefs.getString("pass", "");
  cloudToken = prefs.getString("token", "");
  localKey = prefs.getString("lkey", "");
  readerName = prefs.getString("name", "Vesopa Reader");
  server = prefs.getString("server", DEFAULT_SERVER);

  pn532Ok = pn532::begin(PIN_SDA, PIN_SCL);
  Serial.printf("[reader] Vesopa Reader %s, firmware %s, PN532 %s\n", readerId.c_str(), FW_VERSION, pn532Ok ? "found" : "NOT FOUND (check DIP 1 ON 2 OFF, SDA 22, SCL 21)");

  setupBle();
  connectWifi();
  configTime(0, 0, "pool.ntp.org", "time.google.com");
  xTaskCreatePinnedToCore(cloudTask, "cloud", 12288, nullptr, 1, nullptr, 0);
}

void loop() {
  // Wi-Fi up or down.
  static wl_status_t last = WL_IDLE_STATUS;
  static uint32_t connectingSince = 0;
  const wl_status_t st = WiFi.status();
  if (st != last) {
    last = st;
    if (st == WL_CONNECTED) {
      wifiState = "online";
      Serial.printf("[reader] on Wi-Fi %s at %s\n", ssid.c_str(), WiFi.localIP().toString().c_str());
      static bool webUp = false;
      if (!webUp) { setupWeb(); webUp = true; }
      startMdns();
    } else if (ssid.length()) {
      if (wifiState == "online") connectingSince = millis();
      wifiState = st == WL_CONNECT_FAILED || st == WL_NO_SSID_AVAIL ? "failed" : "connecting";
      if (mdnsUp) { MDNS.end(); mdnsUp = false; }
    }
    infoDirty = true;
  }
  if (st == WL_CONNECTED) { web.handleClient(); startMdns(); }
  else if (ssid.length() && millis() - connectingSince > 30000) { connectingSince = millis(); WiFi.reconnect(); }

  // BOOT held 5 seconds: back to the box.
  static uint32_t bootDown = 0;
  if (digitalRead(PIN_BOOT) == LOW) {
    if (!bootDown) bootDown = millis();
    else if (millis() - bootDown > 5000) { Serial.println("[reader] reset"); prefs.clear(); delay(200); ESP.restart(); }
  } else {
    bootDown = 0;
  }

  cardTick();
  bleTick();
  ledTick();
  delay(5);
}
