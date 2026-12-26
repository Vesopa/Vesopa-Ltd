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
// Board: ESP32 (esp32:esp32:esp32, core 3.x), Partition Scheme "Custom" (partitions.csv here).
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
#include <Update.h>
#include <WebServer.h>
#include <WiFi.h>
#include <WiFiClientSecure.h>
#include <esp_bt.h>
#include <esp_mac.h>
#include <esp_ota_ops.h>
#include <esp_random.h>
#include <time.h>

#include "certs.h"
#include "emv.h"
#include "link_tag.h"
#include "pn532.h"
#include "ws_link.h"
#include "lan_crypto.h"
#include "ble_crypto.h"
#include "ota_sign.h"
#include "vas.h"
#include "smart_tap.h"
#include "tag.h"

#define FW_VERSION "0.13.0"
// Found in the built file by tool/release_firmware.py, so a release is never named the wrong version.
static const char FW_MARK[] = "vesopa-reader-fw:" FW_VERSION;

static const int PIN_SDA = 22;  // as wired on the bench (the reverse of the usual pins)
static const int PIN_SCL = 21;
static const int PIN_LED = 2;
static const int PIN_BOOT = 0;  // hold 5 seconds: forget the Wi-Fi and the pairing
static const uint16_t LOCAL_PORT = 8787;
static const uint32_t JOB_MS = 60 * 1000;
static const uint32_t LINK_MS = 10 * 60 * 1000;  // a link is offered as long as it can be paid (0.13.0)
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
static volatile bool infoDirty = true;
static String pendingClaim;  // a pairing code from the back office, sent once the Wi-Fi is up
// Bluetooth is only for set-up. With it running, the ESP32 has too little memory left to check
// the Vesopa server's certificate (mbedTLS: "X509 - Certificate verification failed"), so it is
// switched off before the first call to the server. Hold BOOT 5 s (restart) to set up again.
static volatile bool bleOn = false;
static volatile bool bleOffAsked = false;
// 0.9.1: a reader that is set up (Wi-Fi and a venue) boots without Bluetooth, because Bluetooth
// started and stopped in a boot leaves the memory in pieces: the largest free block was 19 KB and
// every TLS call failed with "SSL - Memory allocation failed" (bench 2026-12-18, back office showed
// the reader offline). The one boot that still needs Bluetooth is the restart after 90 s off the
// Wi-Fi, so Vesopa Go can reconnect the reader: that restart leaves this mark, kept over a restart.
static const uint32_t BLE_NEXT_BOOT = 0x56424C45;  // "VBLE"
RTC_NOINIT_ATTR static uint32_t bleNextBoot;
// 0.9.2 (owner, 2026-12-18: "enable the Bluetooth as well, so that Vesopa Go can find and connect
// the terminal"; chose "Press BOOT: 3 minutes"): a short press of BOOT restarts the reader with
// Bluetooth on for 3 minutes, so Vesopa Go can find it and connect. The server waits meanwhile
// (Bluetooth and TLS do not fit in memory together); then the reader restarts without Bluetooth.
static const uint32_t BLE_WINDOW_BOOT = 0x56424C57;  // "VBLW"
static const uint32_t BLE_WINDOW_MS = 3 * 60 * 1000;
static uint32_t bleWindowUntil = 0;  // millis() when the window ends; 0 = no window
static volatile bool bleClient = false;    // a phone is connected over Bluetooth
static volatile uint32_t bleHoldUntil = 0;  // keep Bluetooth up until then while a phone is connected
// A phone has used Bluetooth, or Bluetooth was started again, in this boot. Then the ESP32 cannot
// check the server's certificate any more after Bluetooth goes off (heap left too broken up for
// mbedTLS: "-1" on every TLS call until a restart, seen on the bench 2026-12-08), so the reader
// restarts instead (0.6.1); its settings are saved, and a waiting pairing code is kept.
static volatile bool bleUsed = false;
// Keeps Bluetooth up for at least ms more while a phone is connected.
static void bleHold(uint32_t ms) {
  const uint32_t until = millis() + ms;
  if ((int32_t)(until - bleHoldUntil) > 0) bleHoldUntil = until;
}

// ---- Updates over the Wi-Fi (0.10.0; ota_sign.h, vesopa_server/src/reader_firmware.js) ---------
// The server offers a version ({"t":"update"} on the live link, or in the answer to a hello) when
// someone presses Update, or when the venue has "Update automatically" on for this reader. Once no
// payment or tap is in hand, the reader closes the link (one TLS session fits in memory), writes the
// new version into the other slot, checks it and restarts. The new version counts only once it has
// reached the Vesopa server: until then a crash, a restart or 5 minutes without the server puts the
// old one back, and the old one says so in its next hello.
static const uint32_t OTA_PROVE_MS = 5 * 60 * 1000;
static volatile bool otaWaiting = false;  // offered and checked: starts when the reader is idle
static volatile bool updating = false;    // downloading: no job is taken
static volatile bool otaProving = false;  // a new version that has not reached the server yet
static String otaVersion, otaSha;         // the offer (cloudTask only)
static uint32_t otaSize = 0;
static String otaError;                   // told to the server in the next hello
static bool otaRetry = false;             // worth trying again by itself (the network, not the file)

// The Arduino core would call a new version good before setup() has run: the reader decides itself.
extern "C" bool verifyRollbackLater() { return true; }

// The slot a new version goes into; null on a reader still laid out for one version ("Huge APP").
static const esp_partition_t *otaSlot() {
  const esp_partition_t *p = esp_ota_get_next_update_partition(nullptr);
  return p && p != esp_ota_get_running_partition() ? p : nullptr;
}

// ---- The job in hand ----------------------------------------------------------

enum JobState { IDLE, WAITING, DONE };
struct Job {
  String id, kind, currency;
  String purpose;  // identify: member, loyalty, staff, enrol or any
  uint32_t amount = 0;
  bool fromCloud = false;
  bool reported = false;
  uint32_t started = 0;
  volatile bool cancel = false;
  JobState state = IDLE;
  String prompt;
  String url;            // write: what goes on the card; "" wipes it. link: the page a phone opens
  bool replace = false;  // write: also over something that is not ours
  String result;  // JSON
};
static Job job;
static SemaphoreHandle_t jobLock;
static uint32_t quietUntil = 0;  // after a read, ignore the same tap for a moment

struct Guard {
  Guard() { xSemaphoreTake(jobLock, portMAX_DELAY); }
  ~Guard() { xSemaphoreGive(jobLock); }
};

// ---- Always-on role (0.8.0; vesopa_server/src/reader_roles.js) ---------------------------------
// The back office sets it ({"t":"config","role","buzzer"} on the live link). Till (the default):
// the reader waits for a job from Vesopa Go, as before. Check-in, staff clock and kiosk: it listens
// all the time and sends each tap ({"t":"tap"}); the server says ok, refused or unknown, and the
// reader beeps: one short beep ok, three refused, one long unknown. Check-in and clock taps made
// while the server cannot be reached are kept (up to 200, in NVS: a restart keeps them) and sent,
// oldest first and with the time they were made, once it can.

enum Role { ROLE_TILL = 0, ROLE_CHECKIN, ROLE_CLOCK, ROLE_KIOSK };
static const char *ROLE_NAMES[] = {"till", "checkin", "clock", "kiosk"};
static volatile int role = ROLE_TILL;
static volatile int buzzPin = -1;  // none until the back office names one (an active buzzer, + to the pin)
static volatile bool linkUp = false;

static bool buzzerPinOk(int p) {
  static const int ok[] = {4, 5, 12, 13, 14, 15, 16, 17, 18, 19, 23, 25, 26, 27, 32, 33};
  for (int x : ok) if (x == p) return true;
  return false;
}

static const char *TECHS[] = {"tag", "phone", "classic", "ntag213", "ntag215", "ntag216", "ntag", "ultralight", "isodep", "ntag424"};  // new ones at the end: a kept tap holds the place
static uint8_t techIndex(const char *t) {
  for (uint8_t i = 0; i < sizeof(TECHS) / sizeof(*TECHS); i++) if (!strcmp(TECHS[i], t)) return i;
  return 0;
}

struct Tap {           // 48 bytes, as kept in NVS
  uint32_t ts;         // when, in seconds (NTP), or 0 when the clock was not set
  uint32_t id;         // random: the server answers a tap sent twice only once
  uint8_t tech;        // TECHS
  uint8_t flags;       // 1: phone, 2: kept offline (queued), 4: an NTAG 424 SUN message (picc, mac), 8: a card we wrote (picc)
  uint8_t len;
  uint8_t uid[10];
  uint8_t pad[3];
  uint8_t picc[16];    // NTAG 424 DNA: the encrypted id and counter; a card we wrote: its code (tag.h)
  uint8_t mac[8];      // and its CMAC (reader_sun.js on the server checks both)
};
static const size_t TAPQ_MAX = 200;
static Tap tapQ[TAPQ_MAX];
static size_t tapN = 0;
static SemaphoreHandle_t tapLock;
static uint32_t liveTapId = 0, liveTapAt = 0;  // the tap someone is standing at the reader for

struct TapGuard {
  TapGuard() { xSemaphoreTake(tapLock, portMAX_DELAY); }
  ~TapGuard() { xSemaphoreGive(tapLock); }
};

static void rlog(const char *fmt, ...) __attribute__((format(printf, 1, 2)));  // below

// Under TapGuard. Only check-in and clock taps are worth keeping over a restart.
static void saveTaps() {
  if (role != ROLE_CHECKIN && role != ROLE_CLOCK) return;
  if (!tapN) { prefs.remove("taps2"); return; }
  if (prefs.putBytes("taps2", tapQ, tapN * sizeof(Tap)) != tapN * sizeof(Tap)) rlog("could not keep %u taps in flash: they are kept until a restart", (unsigned)tapN);
}

static void dropTap(size_t i) {
  if (i >= tapN) return;
  memmove(&tapQ[i], &tapQ[i + 1], (tapN - i - 1) * sizeof(Tap));
  tapN--;
}

// ---- Beeps and flashes -------------------------------------------------------------------
// Steps in ms: on, off, on, ... and 0 at the end.
static const uint16_t BEEP_OK[] = {90, 0};
static const uint16_t BEEP_REFUSED[] = {90, 90, 90, 90, 90, 0};
static const uint16_t BEEP_UNKNOWN[] = {700, 0};
static volatile int beepWant = 0;  // 1 ok, 2 refused, 3 unknown: set from either core
static int beepLed = -1;            // -1: the pattern is not driving the LED
static void beep(const char *outcome) {
  beepWant = !strcmp(outcome, "ok") ? 1 : !strcmp(outcome, "refused") ? 2 : 3;
}
static void beepTick() {
  static const uint16_t *pat = nullptr;
  static uint8_t step = 0;
  static uint32_t at = 0;
  const int w = beepWant;
  if (w) {
    beepWant = 0;
    pat = w == 1 ? BEEP_OK : w == 2 ? BEEP_REFUSED : BEEP_UNKNOWN;
    step = 0;
    at = millis();
  }
  while (pat && millis() - at >= pat[step]) {
    at += pat[step];
    if (!pat[++step]) pat = nullptr;
  }
  const bool on = pat && !(step & 1);
  const int pin = buzzPin;
  if (pin >= 0) digitalWrite(pin, on);
  beepLed = pat ? on : -1;
}

// ---- Log: to the USB serial monitor and, once paired, to the back office ----

static const size_t LOG_KEEP = 60;
static String logLines[LOG_KEEP];
static size_t logHead = 0, logCount = 0;
// A mutex, not a portMUX critical section: the lines are Arduino Strings, and allocating heap
// inside a critical section (interrupts off) is not safe on the ESP32.
static SemaphoreHandle_t logLock = xSemaphoreCreateMutex();

// Never pass a whole card number here: only scheme and last four (emv.h).
static void rlog(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
static void rlog(const char *fmt, ...) {
  char line[200];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(line, sizeof(line), fmt, ap);
  va_end(ap);
  Serial.printf("[reader] %s\n", line);
  char stamp[16];
  snprintf(stamp, sizeof(stamp), "%lus ", (unsigned long)(millis() / 1000));
  String entry = String(stamp) + line;
  if (!logLock || xSemaphoreTake(logLock, pdMS_TO_TICKS(200)) != pdTRUE) return;
  logLines[(logHead + logCount) % LOG_KEEP] = entry;
  if (logCount < LOG_KEEP) logCount++;
  else logHead = (logHead + 1) % LOG_KEEP;
  xSemaphoreGive(logLock);
}

// Takes up to 20 waiting lines for the server, oldest first.
static size_t takeLogs(String *out, size_t max) {
  size_t n = 0;
  if (!logLock || xSemaphoreTake(logLock, pdMS_TO_TICKS(200)) != pdTRUE) return 0;
  while (logCount && n < max) {
    out[n++] = logLines[logHead];
    logLines[logHead] = String();
    logHead = (logHead + 1) % LOG_KEEP;
    logCount--;
  }
  xSemaphoreGive(logLock);
  return n;
}

// Why startJob() said no.
static const char *busyText() {
  return updating ? "The reader is updating. Try again in a minute." : "The reader is busy with another payment.";
}

// ---- Membership cards in Apple Wallet (0.11.0; vas.h) ----------------------------------------------
// The server says which pass types to ask for ("passes" in the config: the SHA-256 of each), only when
// it holds the key to read them. Asked for while a member's card is awaited: an identify job from Vesopa
// for a member, a card read from the back office, and the check-in and kiosk roles.
static uint8_t passTypes[4][32];
static volatile size_t passCount = 0;
static uint32_t passQuietUntil = 0;       // after a pass is read by an always-on reader: not the same phone again
// A card that never answers the question (four goes in a row) is read the usual way instead.
static uint8_t passMisses = 0, googleMisses = 0;
static String passTap;                    // an always-on reader's pass, for the link (under TapGuard; not kept offline)
static bool passTapGoogle = false;        // it is from Google Wallet
static uint32_t passTapId = 0;

// ---- Membership cards in Google Wallet (0.12.0; smart_tap.h) ---------------------------------------
// The server says to ask ("gst" in the config) when it holds the key. The loop has the phone on the reader
// and asks (gtAsk); cloudTask sends the question up the live link and takes the answer.
enum { GT_IDLE = 0, GT_ASK, GT_SENT, GT_ANSWER, GT_NO };
static volatile bool gstOn = false;
static volatile int gtState = GT_IDLE;
static SemaphoreHandle_t gtLock = xSemaphoreCreateMutex();
static String gtSelect;                   // under gtLock, as the two below
static char gtId[9] = "";
static gtap::Commands gtCommands;
static gtap::Result gtCard;               // the loop's own
static const uint32_t GT_WAIT_MS = 2500;

// ---- Whose card, on a read Vesopa Go asked for over the Wi-Fi (0.12.2) -----------------------------
// Until 0.12.2 such a read never asked a phone for its membership card, so an iPad saw nothing when a
// phone was tapped: only jobs through the server did. Now the reader asks, and as only the server can open
// a card, it asks the server whose it is ("whose" on the live link) while Go waits. The member's number
// comes back and Go takes it as it takes their QR code. Under gtLock; never in the log.
enum { WHO_IDLE = 0, WHO_ASK, WHO_SENT, WHO_ANSWER };
static volatile bool whoOn = false;       // the server knows the question ("whose" in the config)
static volatile int whoState = WHO_IDLE;
static char whoId[9] = "";
static String whoType, whoValue, whoTech, whoUid;  // the question
static String whoNumber, whoText;                  // the answer

static void takePasses(JsonArray a) {
  size_t n = 0;
  uint8_t got[4][32];
  for (JsonVariant v : a) {
    const char *h = v | "";
    if (n == 4 || strlen(h) != 64) continue;
    bool ok = true;
    for (int i = 0; i < 32 && ok; i++) {
      char b[3] = {h[i * 2], h[i * 2 + 1], 0};
      char *end;
      got[n][i] = (uint8_t)strtoul(b, &end, 16);
      ok = !*end;
    }
    if (ok) n++;
  }
  if (n == passCount && !memcmp(got, passTypes, n * 32)) return;
  passCount = 0;  // the other core reads them
  memcpy(passTypes, got, n * 32);
  passCount = n;
  rlog(n ? "Apple Wallet membership cards: on" : "Apple Wallet membership cards: off");
}

// Looks for a card. With passes wanted, iPhones nearby are asked for the membership card in between.
static bool asking = false;
static size_t ear = 0;  // how the chip listens now (pn532::EARS)
// pay: a payment, so iPhones are asked for the bank card, every other time (0.12.4).
static bool findCard(pn532::Target &t, bool passes, bool pay = false) {
  static uint32_t fresh = 0, turned = 0;
  static bool other = false;
  if ((passes || pay) != asking) {
    asking = passes || pay;
    pn532::findRetries(asking ? 0x00 : 0x05);
    if (!asking) pn532::thruTimeout(0x0A);
  }
  if (pn532::find(t)) {
    if (asking) pn532::thruTimeout(0x0A);  // a tag's own questions need the usual time
    fresh = millis();
    return true;
  }
  // Nothing: listen another way every quarter of a second, as a phone answers more faintly than a card
  // (0.12.4). What finds something stays while it is read.
  if (millis() - turned > 250) {
    turned = millis();
    ear = (ear + 1) % pn532::EAR_COUNT;
    pn532::listen(pn532::EARS[ear]);
  }
  // Nothing for a while: the field goes off for a moment, which wakes a card left half way through a read.
  if (millis() - fresh > 1500) {
    pn532::fieldReset();
    fresh = millis();
  }
  if (passes || (pay && (other = !other))) {
    pn532::thruTimeout(0x05);  // nothing answers it: 1.6 ms
    pn532::announce(passes ? pn532::PASSES : pn532::PASS_OR_PAYMENT);
  }
  return false;
}

static bool startJob(const String &id, const String &kind, uint32_t amount, const String &currency, bool fromCloud,
                     const String &purpose = "", const String &prompt = "", const String &url = "", bool replace = false) {
  // The job before was cancelled a moment ago: the loop is letting go of it (0.12.1). Never called from the loop.
  for (int i = 0; i < 250 && job.cancel && job.state == WAITING && job.id != id; i++) delay(10);
  Guard g;
  if (updating) return false;
  if (job.state == WAITING) return job.id == id;  // the same job twice is fine
  job.id = id;
  job.kind = kind;
  job.purpose = purpose.length() ? purpose : "any";
  job.amount = amount;
  job.currency = currency.length() == 3 ? currency : "GBP";
  job.fromCloud = fromCloud;
  job.reported = false;
  job.started = millis();
  job.cancel = false;
  job.url = url;
  job.replace = replace;
  job.prompt = kind == "write" ? "Hold the card still on the reader" : kind == "link" ? "Hold a phone on the reader" : kind == "pay" ? "Tap a card or phone" : (kind == "identify" && prompt.length()) ? prompt.substring(0, 60) : "Tap a card";
  job.result = "";
  job.state = WAITING;
  if (kind == "pay") rlog("test payment of %lu.%02lu %s started (%s): waiting for a tap", (unsigned long)(amount / 100), (unsigned long)(amount % 100), job.currency.c_str(), fromCloud ? "through Vesopa" : "on the Wi-Fi");
  else if (kind == "identify") rlog("identify (%s) started (%s): waiting for a tap", job.purpose.c_str(), fromCloud ? "through Vesopa" : "on the Wi-Fi");
  else if (kind == "write") rlog(url.length() ? "write a membership card: waiting for a card" : "wipe a card: waiting for a card");
  else if (kind == "link") rlog("offering a payment link: waiting for a phone");
  else rlog("card read started (%s): waiting for a tap", fromCloud ? "through Vesopa" : "on the Wi-Fi");
  return true;
}

// phone: the id is a random one (4 bytes starting 0x08), as a phone or watch gives each tap, so it
// names nobody and is no use as a member card.
static void finish(const char *status, const char *message, const emv::Card *card, const String &uid, bool phone = false) {
  // Cancelled while the card was being read: cancelled it is (0.12.1).
  if (job.cancel) { status = "cancelled"; message = "Cancelled"; card = nullptr; }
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
  } else if (uid.length() && !job.cancel) {
    JsonObject c = d["card"].to<JsonObject>();
    c["scheme"] = "tag";
    c["uid"] = uid;
    if (phone) c["phone"] = true;
  }
  String out;
  serializeJson(d, out);
  Guard g;
  job.result = out;
  job.state = DONE;
  job.prompt = "";
  quietUntil = millis() + 2000;
}

// An identify job's answer: what was tapped, never who (the server decides that).
// {"status":"read","credential":{"type":"uid|sun|phone","value":"...","tech":"..."}}
// asCard: also as a plain card's id, for a reader's user who asked to read any card.
static void finishCredential(const char *type, const String &value, const char *tech, const String &uid = "", bool asCard = false) {
  if (job.cancel) return finish("cancelled", "Cancelled", nullptr, "");
  JsonDocument d;
  d["status"] = "read";
  d["test"] = true;
  if (asCard) {
    JsonObject card = d["card"].to<JsonObject>();
    card["scheme"] = "tag";
    card["uid"] = uid;
  }
  JsonObject c = d["credential"].to<JsonObject>();
  c["type"] = type;
  c["value"] = value;
  c["tech"] = tech;
  if (uid.length()) c["uid"] = uid;  // sun: the plain id too, used while the venue has no keys set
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
  if (beepLed >= 0) on = beepLed;  // a tap's answer: the LED flashes with the buzzer
  else if ((int32_t)(ledUntil - millis()) > 0) on = true;  // a result, held for a moment
  else if (updating) on = (millis() / 80) % 2;  // very fast: do not unplug
  else if (job.state == WAITING) on = (millis() / 250) % 2;
  else if (wifiState != "online") on = (millis() / 1000) % 2;
  else on = false;
  if (on != ledOn) { digitalWrite(PIN_LED, on); ledOn = on; }
}

// ---- Reading cards ----------------------------------------------------------------

// {"op":"hunt"} over USB (0.12.4): for ten minutes the reader looks for anything, as in a payment, and its
// blue light is on while it sees something. To find where on a phone, and how close, it is seen.
static uint32_t huntUntil = 0;
static void huntTick() {
  if (!huntUntil || job.state == WAITING || updating || !pn532Ok) return;
  if ((int32_t)(millis() - huntUntil) >= 0) { huntUntil = 0; rlog("hunt: over"); return; }
  static uint32_t said = 0, looks = 0;
  static int seen = 0;
  looks++;
  pn532::Target t;
  if (findCard(t, false, true)) {
    ledUntil = millis() + 700;
    if (++seen == 1 || (t.isoDep() && seen < 4)) rlog("hunt: %s, %u-byte id, at %u dB level %u", t.isoDep() ? "PHONE OR BANK CARD" : "plain card", (unsigned)t.uidLen, pn532::EARS[ear].db, pn532::EARS[ear].level);
    pn532::release();
    pn532::fieldReset();
  }
  if (millis() - said > 10000) {
    rlog("hunt: %lu looks, %d found", (unsigned long)looks, seen);
    said = millis();
    looks = 0;
    seen = 0;
  }
}

static int apduFn(void *, const uint8_t *cmd, size_t len, uint8_t *out, size_t cap) { return pn532::apdu(cmd, len, out, cap); }

static String hexOf(const uint8_t *b, size_t n) {
  static const char *H = "0123456789ABCDEF";
  String s;
  for (size_t i = 0; i < n; i++) { s += H[b[i] >> 4]; s += H[b[i] & 0x0F]; }
  return s;
}

// The loop asks the Vesopa server what to say to this phone, and waits for the answer.
static bool gtAsk(void *, const uint8_t *select, size_t len, gtap::Commands &out) {
  if (!linkUp || !gstOn) return false;
  const uint32_t start = millis();
  xSemaphoreTake(gtLock, portMAX_DELAY);
  snprintf(gtId, sizeof(gtId), "%08lx", (unsigned long)esp_random());
  gtSelect = hexOf(select, len);
  gtState = GT_ASK;
  xSemaphoreGive(gtLock);
  while (gtState < GT_ANSWER && millis() - start < GT_WAIT_MS && linkUp && !job.cancel) delay(2);
  xSemaphoreTake(gtLock, portMAX_DELAY);
  const bool ok = gtState == GT_ANSWER;
  if (ok) out = gtCommands;
  gtState = GT_IDLE;
  xSemaphoreGive(gtLock);
  if (ok) rlog("Google Wallet phone: the server answered in %lu ms", (unsigned long)(millis() - start));
  return ok;
}

// The Google Wallet card in the field; its value for the server when the answer is READ.
static gtap::Outcome readGoogle(String &value) {
  const gtap::Outcome o = gtap::read(apduFn, gtAsk, nullptr, gtCard);
  if (o != gtap::READ) return o;
  value = "";
  value.reserve(12 + 2 * (gtCard.negLen + gtCard.dataLen));
  value += gtId;
  value += '.';
  value += hexOf(gtCard.neg, gtCard.negLen);
  value += '.';
  value += hexOf(gtCard.data, gtCard.dataLen);
  return o;
}

// Asks the server whose card it is. False: no answer in time.
static bool askWhose(const char *type, const String &value, const char *tech, const String &uid, String &number, String &text) {
  if (!linkUp || !whoOn) return false;
  const uint32_t start = millis();
  xSemaphoreTake(gtLock, portMAX_DELAY);
  snprintf(whoId, sizeof(whoId), "%08lx", (unsigned long)esp_random());
  whoType = type;
  whoValue = value;
  whoTech = tech;
  whoUid = uid;
  whoState = WHO_ASK;
  xSemaphoreGive(gtLock);
  while (whoState != WHO_ANSWER && millis() - start < 3000 && linkUp && !job.cancel) delay(2);
  xSemaphoreTake(gtLock, portMAX_DELAY);
  const bool ok = whoState == WHO_ANSWER;
  if (ok) { number = whoNumber; text = whoText; }
  whoState = WHO_IDLE;
  whoValue = whoNumber = whoText = "";
  xSemaphoreGive(gtLock);
  return ok;
}

// A membership card on a read Go asked for itself: Go gets the member's number, or why there is none.
static void finishWhose(const char *type, const String &value, const char *tech, const String &uid = "") {
  String number, text;
  const bool answered = askWhose(type, value, tech, uid, number, text);
  if (job.cancel) return finish("cancelled", "Cancelled", nullptr, "");
  // A card we wrote still has its chip's id, as any plain card.
  if (!number.length() && uid.length()) number = uid;
  if (!answered && !number.length()) {
    rlog("the Vesopa server did not say whose card it is: tap it again");
    Guard g;
    job.prompt = "No answer from Vesopa. Take the phone away, then hold it on the reader again";
    quietUntil = millis() + 700;
    return;
  }
  rlog(answered ? "the Vesopa server knows that card: %s" : "the Vesopa server did not answer: %s", number.length() ? "given to Vesopa Go" : "not a member here");
  if (number.length()) finish("read", text.c_str(), nullptr, number);
  else finish("error", text.length() ? text.c_str() : "That membership card is not known here.", nullptr, "");
  ledUntil = millis() + 800;
}

static const char *googleText(gtap::Outcome o) {
  return o == gtap::CHOOSE ? "locked, or asking which card to use" : o == gtap::NO_CARD ? "no membership card of ours on it"
         : o == gtap::REFUSED ? "it does not know Vesopa's reader key yet" : o == gtap::NO_SERVER ? "the Vesopa server did not answer in time" : "it moved away too soon";
}

// ---- Cards a Vesopa Reader writes (0.12.0; tag.h) ----------------------------------------------------
static pn532::Target *tagField = nullptr;
static bool tagAgain(void *) {
  // A MIFARE Classic that refused a key is found again; only the same card will do.
  pn532::release();
  pn532::Target t;
  for (int i = 0; i < 3; i++) {
    if (pn532::find(t)) return tagField && t.uidLen == tagField->uidLen && !memcmp(t.uid, tagField->uid, t.uidLen);
  }
  return false;
}
static tag::Card tagCard(pn532::Target &t) {
  tagField = &t;
  return {apduFn, tagAgain, nullptr, tag::kindOf(t.sak, t.uidLen), t.uid, t.uidLen};
}
// The code on a card we wrote, or "". again: the card could not be read this time. Held loosely, a card of
// ours looks like one with its own keys, and was taken for a plain card (0.12.3): it gets five goes.
static String writtenCode(pn532::Target &t, bool &again) {
  static uint8_t goes = 0;
  again = false;
  if (t.isoDep()) return String();
  char c[tag::CODE + 1];
  const tag::Outcome o = tag::look(tagCard(t), c);
  if (o == tag::DONE || o == tag::WRONG_CARD) goes = 0;
  else if (++goes < 5) again = true;
  else goes = 0;
  if (again) {
    pn532::release();
    pn532::fieldReset();  // so the card starts afresh
  }
  return String(c);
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

// What was tapped, from its SAK and (NTAG) its GET_VERSION; the card is still in the field.
// phone: a random id (4 bytes starting 0x08), new on every tap, so it names nobody.
static const char *techOf(const pn532::Target &t, bool &phone) {
  phone = t.uidLen == 4 && t.uid[0] == 0x08;
  if (phone) return "phone";
  if (t.sak == 0x08 || t.sak == 0x18 || t.sak == 0x09) return "classic";
  if (t.sak == 0x00 && t.uidLen == 7) {
    // NTAG21x / Ultralight: GET_VERSION says which (byte 6: 0x0F 213, 0x11 215, 0x13 216).
    const uint8_t gv[] = {0x60};
    uint8_t v[16];
    const int n = pn532::thru(gv, sizeof(gv), v, sizeof(v));
    if (n >= 8 && v[2] == 0x04) return v[6] == 0x0F ? "ntag213" : v[6] == 0x11 ? "ntag215" : v[6] == 0x13 ? "ntag216" : "ntag";
    return "ultralight";
  }
  if (t.isoDep()) return "isodep";  // NTAG 424 DNA among them: its SUN message is phase 5
  return "tag";
}

// NTAG 424 DNA (0.9.0, phase 5): the URL in its NDEF file, which carries the SUN message (the
// encrypted id and tap counter, and a CMAC) when the tag is set up for it; "" otherwise, or for a
// bank card or anything else that has no NDEF application. Only the server can check it.
static String readSunUrl() {
  uint8_t r[220];
  static const uint8_t selApp[] = {0x00, 0xA4, 0x04, 0x00, 0x07, 0xD2, 0x76, 0x00, 0x00, 0x85, 0x01, 0x01, 0x00};
  int n = pn532::apdu(selApp, sizeof(selApp), r, sizeof(r));
  if (n < 2 || r[n - 2] != 0x90) return "";
  static const uint8_t selFile[] = {0x00, 0xA4, 0x00, 0x0C, 0x02, 0xE1, 0x04};
  n = pn532::apdu(selFile, sizeof(selFile), r, sizeof(r));
  if (n < 2 || r[n - 2] != 0x90) return "";
  static const uint8_t len2[] = {0x00, 0xB0, 0x00, 0x00, 0x02};
  n = pn532::apdu(len2, sizeof(len2), r, sizeof(r));
  if (n != 4 || r[2] != 0x90) return "";
  const size_t nlen = (r[0] << 8) | r[1];
  if (nlen < 6 || nlen > 200) return "";
  const uint8_t body[] = {0x00, 0xB0, 0x00, 0x02, (uint8_t)nlen};
  n = pn532::apdu(body, sizeof(body), r, sizeof(r));
  if (n != (int)nlen + 2 || r[nlen] != 0x90) return "";
  // One short URI record: header (SR set), type length 1, payload length, [id length], "U", payload.
  const uint8_t hdr = r[0];
  if (!(hdr & 0x10) || r[1] != 1) return "";
  size_t off = 3 + ((hdr & 0x08) ? 1 : 0);
  const size_t idLen = (hdr & 0x08) ? r[3] : 0;
  if (off >= nlen || r[off] != 'U') return "";
  off += 1 + idLen;
  const size_t pl = r[2];
  if (!pl || off + pl > nlen) return "";
  static const char *PREFIX[] = {"", "http://www.", "https://www.", "http://", "https://"};
  String url = r[off] < 5 ? PREFIX[r[off]] : "";
  for (size_t i = 1; i < pl; i++) {
    const char c = (char)r[off + i];
    if (c <= ' ' || c > '~' || c == '"' || c == '\'' || c == '<' || c == '>') return "";
    url += c;
  }
  return url.indexOf('=') >= 0 ? url : "";
}

// The hex after "name=" in the URL, into out (n bytes). False when it is not there.
static bool urlHex(const String &url, const char *const *names, uint8_t *out, size_t n) {
  for (const char *const *nm = names; *nm; nm++) {
    for (const char *sep : {"?", "&"}) {
      const int at = url.indexOf(String(sep) + *nm + "=");
      if (at < 0) continue;
      const int from = at + strlen(*nm) + 2;
      if ((int)url.length() < from + (int)n * 2) return false;
      for (size_t i = 0; i < n; i++) {
        char h[3] = {url[from + i * 2], url[from + i * 2 + 1], 0};
        char *end;
        out[i] = (uint8_t)strtoul(h, &end, 16);
        if (*end) return false;
      }
      return true;
    }
  }
  return false;
}

// A link job (0.13.0; pay by bank, vesopa_server/src/reader_bank.js): the reader is a tag with the link on it,
// so a phone held on it opens the page. Offered until the server takes it back: a phone that let go too soon,
// or somebody else's, can be followed by another.
static void offerTick() {
  static ltag::Tag tag;
  static String offered;     // the job the tag was filled for
  static bool waiting = false;
  static uint8_t failed = 0;
  auto end = [](const char *status, const char *message) {
    if (waiting) pn532::tagEnd();
    waiting = asking = false;
    offered = "";
    finish(status, message, nullptr, "");
  };
  if (job.cancel) { rlog("the link is no longer offered"); return end("cancelled", "Cancelled"); }
  if (!pn532Ok) { waiting = false; return end("error", "The reader's NFC board is not answering. Unplug the reader for ten seconds."); }
  if (millis() - job.started > LINK_MS) return end("timeout", "No phone took the link");
  if (offered != job.id) {
    if (!tag.set(job.url.c_str())) return end("error", "That link cannot be offered");
    offered = job.id;
    failed = 0;
  }
  if (!waiting) {
    waiting = pn532::tagWait();
    if (!waiting && ++failed > 20) return end("error", "The NFC board cannot offer a link");
    return;
  }
  if (!pn532::tagHeld(20)) return;
  // A phone is on the reader: answer it until it goes, two seconds at most.
  tag.restart();
  static uint8_t in[270], out[ltag::MAX_READ + 2];
  size_t asked = 0;
  for (const uint32_t from = millis(); millis() - from < 2000 && !job.cancel;) {
    const int n = pn532::tagGet(in, sizeof(in), 400);
    if (n < 0) break;
    asked++;
    if (!pn532::tagPut(out, tag.answer(in, n, out))) break;
  }
  pn532::tagEnd();
  waiting = false;  // offered again on the next turn
  failed = 0;
  if (tag.taken()) {
    rlog("a phone took the payment link");
    beep("ok");
    ledUntil = millis() + 800;
  } else {
    rlog("a phone was there but did not read the link (%u questions)", (unsigned)asked);
  }
}

static void cardTick() {
  if (job.state != WAITING) return;
  if (job.kind == "link") return offerTick();
  if (job.cancel) { rlog("cancelled"); finish("cancelled", "Cancelled", nullptr, ""); return; }
  // Said at once, where it used to say that no card was tapped (0.12.4).
  if (!pn532Ok) { finish("error", "The reader's NFC board is not answering. Unplug the reader for ten seconds.", nullptr, ""); return; }
  // Go's own read over the Wi-Fi: phones are asked too, while the server is there to say whose card it is.
  const bool mine = !job.fromCloud && job.kind == "read" && whoOn && linkUp;
  const bool member = mine || (job.fromCloud && (job.kind == "read" || (job.kind == "identify" && (job.purpose == "member" || job.purpose == "loyalty" || job.purpose == "any"))));
  const bool passes = passCount && member;
  const bool google = gstOn && linkUp && member;
  if (millis() - job.started > JOB_MS) { rlog("no card was tapped in time"); finish("timeout", "No card was tapped", nullptr, ""); return; }
  if ((int32_t)(quietUntil - millis()) > 0) return;
  pn532::Target t;
  if (!findCard(t, passes, job.kind == "pay")) { passMisses = googleMisses = 0; return; }
  const String uid = hexOf(t.uid, t.uidLen);
  rlog("card in the field: id %s, %s", uid.c_str(), t.isoDep() ? "bank card or phone" : "tag or plain card");
  if (passes && t.isoDep() && passMisses < 4) {
    vas::Result got;
    const vas::Outcome o = vas::read(apduFn, nullptr, passTypes, passCount, got);
    passMisses = o == vas::FAILED ? passMisses + 1 : 0;
    if (o != vas::NOT_APPLE) {
      pn532::release();
      if (o == vas::READ) {
        rlog("Apple Wallet membership card read (the Vesopa server opens it)");
        if (mine) return finishWhose("vas", hexOf(got.data, got.len), "applepass");
        finishCredential("vas", hexOf(got.data, got.len), "applepass");
        ledUntil = millis() + 800;
        return;
      }
      rlog("iPhone: %s", o == vas::LOCKED ? "the membership card is on its screen, waiting for Face ID or the passcode" : o == vas::NO_CARD ? "no membership card of ours chosen" : "it moved away too soon");
      Guard g;
      job.prompt = o == vas::LOCKED ? "Unlock the iPhone, then hold it on the reader again"
                   : o == vas::NO_CARD ? "No membership card on that iPhone. Open it in Wallet, or scan its QR code"
                                       : "Hold the iPhone on the reader a little longer";
      quietUntil = millis() + (o == vas::FAILED ? 150 : 600);
      return;
    }
  }
  if (job.kind == "write") {
    if (t.isoDep()) {
      pn532::release();
      Guard g;
      job.prompt = "That is a phone or a bank card. Use a plain NFC card or tag.";
      quietUntil = millis() + 1000;
      return;
    }
    const bool wipe = !job.url.length();
    char old[tag::CODE + 1];
    const tag::Outcome o = tag::write(tagCard(t), job.url.c_str(), job.replace, old);
    const char *tech = "classic";
    if (o == tag::DONE && tag::kindOf(t.sak, t.uidLen) == tag::TYPE2) { bool phone; tech = techOf(t, phone); }
    pn532::release();
    if (o == tag::MOVED) {
      rlog("the card moved while it was being written: trying again");
      Guard g;
      job.prompt = "Hold the card flat and still on the reader";
      quietUntil = millis() + 150;
      return;
    }
    if (o != tag::DONE) {
      const char *why = o == tag::FOREIGN ? "This card already holds something else. Tick \"Replace what is on it\" to use it anyway."
                        : o == tag::TOO_SMALL ? "This card has too little memory. Use an NTAG213, 215 or 216."
                        : o == tag::PROTECTED ? "This card is write-protected or has its own keys, so it cannot be written."
                                              : "This kind of card cannot be written. Use an NTAG213, 215 or 216, or a MIFARE Classic.";
      rlog("not written: %s", why);
      finish("error", why, nullptr, "");
      beep("refused");
      return;
    }
    rlog(wipe ? "card wiped (%s)" : "membership card written and read back (%s)", tech);
    JsonDocument d;
    d["status"] = "written";
    d["test"] = true;
    if (old[0]) d["old"] = old;
    JsonObject c = d["credential"].to<JsonObject>();
    c["type"] = "uid";
    c["value"] = uid;
    c["tech"] = tech;
    String out;
    serializeJson(d, out);
    beep("ok");
    ledUntil = millis() + 800;
    Guard g;
    job.result = out;
    job.state = DONE;
    job.prompt = "";
    quietUntil = millis() + 2000;
    return;
  }
  if (google && t.isoDep() && googleMisses < 4) {
    String value;
    const gtap::Outcome o = readGoogle(value);
    googleMisses = o == gtap::FAILED ? googleMisses + 1 : 0;
    if (o == gtap::READ) {
      pn532::release();
      rlog("Google Wallet membership card read (the Vesopa server opens it)");
      if (mine) return finishWhose("gst", value, "googlepass");
      finishCredential("gst", value, "googlepass");
      ledUntil = millis() + 800;
      return;
    }
    if (o != gtap::NOT_GOOGLE) {
      rlog("Google Wallet phone: %s (%04X)", googleText(o), gtCard.sw);
      pn532::release();
      if (o == gtap::CHOOSE) pn532::fieldReset();
      Guard g;
      job.prompt = o == gtap::CHOOSE ? "Unlock the phone, or choose the card on it, and hold it on the reader again"
                   : o == gtap::NO_CARD ? "No membership card in Google Wallet on that phone. Add it, or scan its QR code"
                   : o == gtap::REFUSED ? "Open Google Wallet on that phone while it is online, then hold it on the reader again"
                                        : "Hold the phone on the reader a little longer";
      quietUntil = millis() + (o == gtap::FAILED ? 150 : 700);
      return;
    }
  }
  // A card one of our readers wrote: its code, tied to this chip.
  bool again = false;
  const String own = (job.fromCloud || mine) && job.kind != "pay" ? writtenCode(t, again) : String();
  if (again) {
    rlog("the card could not be read whole: trying again");
    Guard g;
    job.prompt = "Hold the card flat and still on the reader";
    quietUntil = millis() + 60;
    return;
  }
  if (own.length()) {
    bool phone;
    const char *tech = techOf(t, phone);
    pn532::release();
    rlog("written membership card read (%s)", tech);
    if (mine) return finishWhose("tag", own, tech, uid);
    finishCredential("tag", own, tech, uid, job.kind == "read");
    ledUntil = millis() + 800;
    return;
  }
  if (job.kind == "identify") {
    bool phone;
    const char *tech = techOf(t, phone);
    const String sun = !phone && t.isoDep() && t.uidLen == 7 ? readSunUrl() : String();
    pn532::release();
    if (phone) rlog("phone or watch: its id is new on every tap, so the member QR in the app is the way");
    else if (sun.length()) rlog("identify: NTAG 424 DNA secure tap read (the server checks it)");
    else rlog("identify: %s tag read (%u-byte id)", tech, (unsigned)t.uidLen);
    if (sun.length()) finishCredential("sun", sun, "ntag424", uid);
    else finishCredential(phone ? "phone" : "uid", uid, tech);
    ledUntil = millis() + 800;
    return;
  }
  if (job.kind == "read") {
    pn532::release();
    // A random id: a phone or watch (or a bank card that hides its id). It changes on every tap.
    const bool phone = t.uidLen == 4 && t.uid[0] == 0x08;
    if (phone) rlog("phone or wallet (a new random id each tap): use Test payment for Apple Pay or Google Pay");
    finish("read", "", nullptr, uid, phone);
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
    rlog("test payment approved (no money taken): %s ****%s%s", card.scheme, card.last4, card.wallet ? " on a phone or watch" : "");
  } else if (strncmp(card.error, "Unlock", 6) == 0) {
    // The phone showed its card but was not unlocked: wait for the next tap.
    rlog("%s", card.error);
    Guard g;
    job.prompt = card.error;
    quietUntil = millis() + 1000;
  } else {
    rlog("could not finish the read: %s", card.error);
    // Couldn't read it this time: say so and keep waiting.
    Guard g;
    job.prompt = String(card.error) + ". Try again.";
    quietUntil = millis() + 1000;
  }
}

// An always-on reader between jobs: every tap goes to the server (linkTick sends the queue).
static void roleTick() {
  const int r = role;
  // A tap no answer came back for in 4 s: a check-in or clock tap is kept for later (one short
  // beep: taken), a kiosk tap is dropped (one long beep: not known).
  if (liveTapId && (!linkUp || millis() - liveTapAt > 4000)) {
    TapGuard g;
    for (size_t i = 0; i < tapN; i++) {
      if (tapQ[i].id != liveTapId) continue;
      if (r == ROLE_CHECKIN || r == ROLE_CLOCK) {
        tapQ[i].flags |= 2;
        saveTaps();
        beep("ok");
        rlog("no answer from the server: tap kept, sent when it is back (%u waiting)", (unsigned)tapN);
      } else {
        dropTap(i);
        beep("unknown");
        rlog("no answer from the server: tap not checked");
      }
      break;
    }
    if (passTapId == liveTapId) {
      passTapId = 0;
      passTap = "";
      beep("unknown");
      rlog("no answer from the server: the Wallet card was not checked");
    }
    liveTapId = 0;
  }
  if (r == ROLE_TILL || !pn532Ok || updating || job.state == WAITING) return;  // a job from Go comes first
  static uint32_t nextPoll = 0;
  if ((int32_t)(nextPoll - millis()) > 0) return;
  const bool passes = passCount && (r == ROLE_CHECKIN || r == ROLE_KIOSK) && (int32_t)(passQuietUntil - millis()) <= 0;
  nextPoll = millis() + (passes ? 60 : 150);
  pn532::Target t;
  if (!findCard(t, passes)) { passMisses = googleMisses = 0; return; }
  if (passes && t.isoDep() && passMisses < 4) {
    vas::Result got;
    const vas::Outcome o = vas::read(apduFn, nullptr, passTypes, passCount, got);
    passMisses = o == vas::FAILED ? passMisses + 1 : 0;
    if (o != vas::NOT_APPLE) {
      pn532::release();
      if (o != vas::READ) {
        // On its screen, waiting for Face ID: the next go reads it. No beep, so nobody walks on.
        static uint32_t said = 0;
        if (millis() - said > 3000) { said = millis(); rlog("iPhone: %s", o == vas::LOCKED ? "waiting for Face ID or the passcode" : o == vas::NO_CARD ? "no membership card of ours chosen" : "it moved away too soon"); }
        nextPoll = millis() + (o == vas::FAILED ? 100 : 500);
        return;
      }
      passQuietUntil = millis() + 5000;
      TapGuard g;
      passTap = hexOf(got.data, got.len);
      passTapGoogle = false;
      passTapId = liveTapId = esp_random() | 1;
      liveTapAt = millis();
      ledUntil = millis() + 300;
      rlog("%s tap: Apple Wallet membership card", ROLE_NAMES[r]);
      return;
    }
  }
  if (gstOn && linkUp && (r == ROLE_CHECKIN || r == ROLE_KIOSK) && (int32_t)(passQuietUntil - millis()) <= 0 && t.isoDep() && googleMisses < 4) {
    String value;
    const gtap::Outcome o = readGoogle(value);
    googleMisses = o == gtap::FAILED ? googleMisses + 1 : 0;
    if (o != gtap::NOT_GOOGLE) {
      pn532::release();
      if (o != gtap::READ) {
        static uint32_t said = 0;
        if (millis() - said > 3000) { said = millis(); rlog("Google Wallet phone: %s (%04X)", googleText(o), gtCard.sw); }
        if (o == gtap::CHOOSE) pn532::fieldReset();
        nextPoll = millis() + (o == gtap::FAILED ? 100 : 600);
        return;
      }
      passQuietUntil = millis() + 5000;
      TapGuard g;
      passTap = value;
      passTapGoogle = true;
      passTapId = liveTapId = esp_random() | 1;
      liveTapAt = millis();
      ledUntil = millis() + 300;
      rlog("%s tap: Google Wallet membership card", ROLE_NAMES[r]);
      return;
    }
  }
  // The iPhone that was just read is still there: its id is new each time, so it is told by that.
  if (t.uidLen == 4 && t.uid[0] == 0x08 && (int32_t)(passQuietUntil - millis()) > 0) {
    pn532::release();
    if ((int32_t)(passQuietUntil - millis()) < 1500) passQuietUntil = millis() + 1500;  // until it is taken away
    return;
  }
  bool again = false;
  const String own = writtenCode(t, again);  // a card one of our readers wrote
  if (again) return;
  bool phone;
  const char *tech = techOf(t, phone);
  // An NTAG 424 DNA's SUN message, kept as its two parts (the queue keeps 48 bytes a tap).
  static const char *const PICC[] = {"picc_data", "e", "p", nullptr};
  static const char *const MAC[] = {"cmac", "c", "m", nullptr};
  uint8_t picc[16], mac[8];
  bool sun = false;
  if (!phone && t.isoDep() && t.uidLen == 7) {
    const String url = readSunUrl();
    sun = url.length() && urlHex(url, PICC, picc, 16) && urlHex(url, MAC, mac, 8);
    if (sun) tech = "ntag424";
  }
  pn532::release();
  // The same card again within 3 s (still on the reader, or tapped twice): one tap.
  static uint8_t lastUid[10];
  static uint8_t lastLen = 0;
  static uint32_t lastAt = 0;
  const bool same = t.uidLen == lastLen && !memcmp(t.uid, lastUid, lastLen);
  const uint32_t prev = lastAt;
  lastAt = millis();
  lastLen = t.uidLen;
  memcpy(lastUid, t.uid, t.uidLen);
  if (same && millis() - prev < 3000) return;
  Tap tap = {};
  const time_t now = time(nullptr);
  tap.ts = now > 1600000000 ? (uint32_t)now : 0;
  tap.id = esp_random() | 1;
  tap.tech = techIndex(tech);
  tap.flags = (phone ? 1 : 0) | (sun ? 4 : 0);
  tap.len = t.uidLen;
  memcpy(tap.uid, t.uid, t.uidLen);
  if (sun) { memcpy(tap.picc, picc, 16); memcpy(tap.mac, mac, 8); }
  else if (own.length() && tag::pack(own.c_str(), tap.picc)) tap.flags |= 8;
  {
    TapGuard g;
    if (tapN == TAPQ_MAX) { dropTap(0); rlog("tap queue full: the oldest tap was dropped"); }
    tapQ[tapN++] = tap;
    liveTapId = tap.id;
    liveTapAt = millis();
  }
  ledUntil = millis() + 300;
  rlog("%s tap: %s (%u-byte id)", ROLE_NAMES[r], tech, (unsigned)t.uidLen);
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
    d["secure"] = 1;  // jobs only through /v1/secure (lan_crypto.h)
    String out;
    serializeJson(d, out);
    sendJson(200, out);
  });
  // Every job on the Wi-Fi is sealed with AES-256-GCM (lan_crypto.h): a request the pairing key
  // did not seal, or one seen before, is refused. The plain routes are gone; an older Vesopa Go
  // gets 426 here and goes through the Vesopa server (TLS) instead.
  web.on("/v1/secure", HTTP_POST, [] {
    if (!localKey.length()) return sendJson(401, "{\"error\":\"This reader is paired to another Vesopa Go device.\"}");
    JsonDocument env;
    if (deserializeJson(env, web.arg("plain"))) return sendJson(400, "{\"error\":\"Not sealed.\"}");
    const String n = env["n"] | "", c = env["c"] | "";
    String plain;
    if (!lan::open(readerId, n, c, plain)) return sendJson(401, "{\"error\":\"This reader is paired to another Vesopa Go device.\"}");
    JsonDocument d;
    if (deserializeJson(d, plain) || !lan::fresh(d["ts"] | 0.0)) return sendJson(400, "{\"error\":\"That request is too old. Check the time on this device.\"}");
    const String op = d["op"] | "";
    int code = 200;
    String out;
    if (op == "ping") {
      // Opening the request at all proves this device holds the pairing key.
      JsonDocument p;
      p["ok"] = true;
      p["keyed"] = true;
      p["id"] = readerId;
      p["fw"] = FW_VERSION;
      p["busy"] = job.state == WAITING;
      p["pn532"] = pn532Ok;
      serializeJson(p, out);
    } else if (op == "job") {
      const String id = d["id"] | "", kind = d["kind"] | "";
      const uint32_t amount = d["amount_minor"] | 0;
      if (id.length() < 4 || id.length() > 40 || (kind != "pay" && kind != "read" && kind != "identify") || (kind == "pay" && amount == 0)) {
        code = 400, out = "{\"error\":\"Which job?\"}";
      } else if (!pn532Ok) {
        code = 503, out = "{\"error\":\"The reader's NFC board is not answering. Unplug the reader for ten seconds.\"}";
      } else if (!startJob(id, kind, amount, d["currency"] | "GBP", false, d["purpose"] | "", d["prompt"] | "")) {
        code = 409, out = String("{\"error\":\"") + busyText() + "\"}";
      } else {
        out = jobJson();
      }
    } else if (op == "status") {
      if (String(d["id"] | "") != job.id) code = 404, out = "{\"error\":\"No such job.\"}";
      else out = jobJson();
    } else if (op == "cancel") {
      if (String(d["id"] | "") == job.id && job.state == WAITING) job.cancel = true;
      out = "{\"ok\":true}";
    } else {
      code = 400, out = "{\"error\":\"What should the reader do?\"}";
    }
    const String sealed = lan::seal(readerId, n, out);
    if (!sealed.length()) return sendJson(500, "{\"error\":\"Could not seal the answer.\"}");
    sendJson(code, sealed);
  });
  // The plain routes of firmware 0.3 and older: refused, so no card data crosses the Wi-Fi in the clear.
  static const char *upgrade = "{\"error\":\"This reader only takes encrypted requests. Update Vesopa Go.\"}";
  web.on("/job", HTTP_POST, [] { sendJson(426, upgrade); });
  web.on("/job", HTTP_GET, [] { sendJson(426, upgrade); });
  web.on("/job/cancel", HTTP_POST, [] { sendJson(426, upgrade); });
  web.onNotFound([] { sendJson(404, "{\"error\":\"Not here.\"}"); });
  web.begin();
}

// The little server has a task of its own (0.12.1): in the loop it could not answer while a card was being
// read, a second or more, and Vesopa Go's Cancel was lost. What it touches of the job is under Guard.
static void webTask(void *) {
  for (;;) {
    if (WiFi.status() == WL_CONNECTED) web.handleClient();
    delay(4);
  }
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

// Asks loop() to switch Bluetooth off and waits up to 2 s. False while it is still on (Go is
// finishing a Bluetooth set-up): the caller tries again shortly.
static bool bleOffForServer() {
  if (!bleOn) return true;
  if (bleWindowUntil && (int32_t)(millis() - bleWindowUntil) < 0) return false;  // BOOT window: keep Bluetooth
  bleOffAsked = true;
  for (int i = 0; i < 100 && bleOn; i++) delay(20);
  return !bleOn;
}

// ---- The live link (WebSocket over TLS, ws_link.h) --------------------------------------
// Kept open while the reader holds a token: jobs arrive the moment they exist. When it is down,
// or the server does not offer it yet, the reader asks over HTTPS as before.

static WsLink liveLink;
static uint32_t linkRetryAt = 0, linkBackoff = 2000, linkHello = 0;
static bool linkWasOpen = false;
static int linkLastFail = 0;

static bool sendLink(JsonDocument &d) {
  String out;
  serializeJson(d, out);
  return liveLink.sendText(out);
}

static void otaFail(bool retry, const String &why) {
  otaError = why.substring(0, 120);
  otaRetry = retry;
  otaWaiting = false;
  rlog("update: %s", otaError.c_str());
}

// What a hello says about updates; the error goes once (otaHelloSent()).
static void otaHello(JsonDocument &d) {
  if (otaSlot()) d["ota"] = 1;
  if (otaWaiting) d["ota_wait"] = true;
  if (otaError.length()) {
    d["ota_error"] = otaError;
    d["ota_retry"] = otaRetry;
  }
}

// The server has answered this version: it works, so it stays.
static void otaProved() {
  if (!otaProving) return;
  otaProving = false;
  esp_ota_mark_app_valid_cancel_rollback();
  prefs.remove("otaTo");
  rlog("update done: firmware %s reached the Vesopa server and is kept", FW_VERSION);
}

// An offer from the server: {"version","size","sha256","sig"}. Nothing is downloaded unless Vesopa signed it.
static void takeOffer(JsonObject m) {
  if (updating || otaWaiting) return;
  const String version = m["version"] | "", sha = m["sha256"] | "", sig = m["sig"] | "";
  const uint32_t size = m["size"] | 0;
  if (version == FW_VERSION) return;  // the hello says so already
  const esp_partition_t *slot = otaSlot();
  if (!slot) return otaFail(false, "This reader needs one update by USB cable first");
  if (!ota::newer(version.c_str(), FW_VERSION)) return otaFail(false, "Refused: not a newer version");
  if (!size || size > slot->size) return otaFail(false, "Refused: the new version does not fit");
  if (!ota::genuine(version.c_str(), size, sha.c_str(), sig.c_str())) return otaFail(false, "Refused: not signed by Vesopa");
  otaVersion = version;
  otaSha = sha;
  otaSize = size;
  otaWaiting = true;
  rlog("update to %s offered and genuine: it starts when the reader is idle", version.c_str());
}

// What this reader can do and what it is made of, for the server and admin.vesopa.com (0.12.0).
static void aboutMe(JsonDocument &d) {
  d["gst"] = 1;    // reads Google Wallet cards
  d["whose"] = 1;  // asks whose card it is on Vesopa Go's own reads (0.12.2)
  d["write"] = 1;  // writes cards
  static char key[17] = "";
  if (!key[0]) ota::fingerprint(key);
  static const char *reset = [] {
    switch (esp_reset_reason()) {
      case ESP_RST_POWERON: return "power on";
      case ESP_RST_SW: return "restart";
      case ESP_RST_PANIC: return "crash";
      case ESP_RST_BROWNOUT: return "low power";
      case ESP_RST_INT_WDT: case ESP_RST_TASK_WDT: case ESP_RST_WDT: return "watchdog";
      default: return "other";
    }
  }();
  JsonObject b = d["board"].to<JsonObject>();
  b["chip"] = ESP.getChipModel();
  b["mac"] = WiFi.macAddress();
  b["flash_kb"] = ESP.getFlashChipSize() / 1024;
  b["heap"] = ESP.getFreeHeap();
  b["block"] = ESP.getMaxAllocHeap();
  b["rssi"] = WiFi.RSSI();
  b["up"] = millis() / 1000;
  b["reset"] = reset;
  b["ota_key"] = key;
  b["nfc"] = pn532Ok;
}

static void linkHelloNow() {
  JsonDocument d;
  d["t"] = "hello";
  d["fw"] = FW_VERSION;
  d["ip"] = WiFi.localIP().toString();
  d["port"] = LOCAL_PORT;
  d["roles"] = 1;  // 0.8.0: send this reader its role ({"t":"config"})
  d["passes"] = 1;  // 0.11.0: and the Apple Wallet pass types to ask for
  aboutMe(d);
  otaHello(d);
  if (sendLink(d)) otaError = "";
  linkHello = millis();
}

static size_t unhex(const String &s, uint8_t *out, size_t cap) {
  const size_t n = s.length() / 2;
  if (s.length() % 2 || n > cap) return 0;
  for (size_t i = 0; i < n; i++) {
    const char h[3] = {s[i * 2], s[i * 2 + 1], 0};
    char *end;
    out[i] = (uint8_t)strtoul(h, &end, 16);
    if (*end) return 0;
  }
  return n;
}

static void onLinkText(const char *text, size_t len) {
  JsonDocument m;
  if (deserializeJson(m, text, len)) return;
  const String t = m["t"] | "";
  if (t == "job") {
    const String id = m["id"] | "";
    if (!startJob(id, m["kind"] | "pay", m["amount_minor"] | 0, m["currency"] | "GBP", true, m["purpose"] | "", m["prompt"] | "", m["url"] | "", m["replace"] | false)) {
      JsonDocument d;
      d["t"] = "result";
      d["id"] = id;
      d["status"] = "error";
      d["message"] = busyText();
      sendLink(d);
    }
  } else if (t == "cancel" || t == "hello") {
    Guard g;
    if (t == "cancel") {
      if (job.state == WAITING && job.id == (m["id"] | "")) job.cancel = true;
    } else {
      for (JsonVariant c : m["cancel"].as<JsonArray>()) if (job.state == WAITING && job.id == c.as<String>()) job.cancel = true;
    }
  } else if (t == "gtap") {
    // The commands for the Google Wallet phone on the reader now.
    const String neg = m["neg"] | "", get = m["get"] | "";
    xSemaphoreTake(gtLock, portMAX_DELAY);
    if (gtState == GT_SENT && !strcmp(gtId, m["id"] | "")) {
      gtCommands.negLen = unhex(neg, gtCommands.neg, sizeof(gtCommands.neg));
      gtCommands.getLen = unhex(get, gtCommands.get, sizeof(gtCommands.get));
      gtCommands.seq = m["seq"] | 0;
      gtState = gtCommands.negLen && gtCommands.getLen ? GT_ANSWER : GT_NO;
    }
    xSemaphoreGive(gtLock);
  } else if (t == "whose") {
    // Whose card it is, for finishWhose().
    xSemaphoreTake(gtLock, portMAX_DELAY);
    if (whoState == WHO_SENT && !strcmp(whoId, m["id"] | "")) {
      whoNumber = m["number"] | "";
      whoText = m["message"] | "";
      whoState = WHO_ANSWER;
    }
    xSemaphoreGive(gtLock);
  } else if (t == "config") {
    whoOn = (m["whose"] | 0) == 1;
    takePasses(m["passes"].as<JsonArray>());
    const bool gst = (m["gst"] | 0) == 1;
    if (gst != gstOn) { gstOn = gst; rlog(gst ? "Google Wallet membership cards: on" : "Google Wallet membership cards: off"); }
    const String r = m["role"] | "till";
    int want = ROLE_TILL;
    for (int i = 0; i < 4; i++) if (r == ROLE_NAMES[i]) want = i;
    const int pin = m["buzzer"] | -1;
    const int newPin = buzzerPinOk(pin) ? pin : -1;
    if (want != role) {
      role = want;
      prefs.putUChar("role", want);
      rlog("role: %s%s", ROLE_NAMES[want], want == ROLE_TILL ? " (waits for Vesopa Go)" : " (listening for taps)");
      // Taps kept under the old role would be read under the new one: they are let go.
      { TapGuard g; tapN = 0; liveTapId = 0; prefs.remove("taps2"); }
    }
    if (newPin != buzzPin) {
      const int old = buzzPin;
      buzzPin = -1;
      if (old >= 0) { digitalWrite(old, LOW); pinMode(old, INPUT); }
      if (newPin >= 0) { pinMode(newPin, OUTPUT); digitalWrite(newPin, LOW); }
      buzzPin = newPin;
      prefs.putChar("buzz", newPin);
      if (newPin >= 0) rlog("buzzer on GPIO %d", newPin); else rlog("no buzzer");
    }
  } else if (t == "update") {
    takeOffer(m.as<JsonObject>());
  } else if (t == "tap_result") {
    const uint32_t id = strtoul(m["id"] | "0", nullptr, 16);
    const String outcome = m["outcome"] | "unknown";
    const bool retry = m["retry"] | false;
    if (!retry) {
      TapGuard g;
      for (size_t i = 0; i < tapN; i++) {
        if (tapQ[i].id != id) continue;
        const bool kept = tapQ[i].flags & 2;
        dropTap(i);
        if (kept) saveTaps();
        break;
      }
      if (id == passTapId) { passTapId = 0; passTap = ""; }
      if (id == liveTapId) { liveTapId = 0; beep(outcome.c_str()); }
    }
    rlog("tap %s: %s", outcome.c_str(), (const char *)(m["message"] | ""));
  } else if (t == "beep") {
    beep(m["outcome"] | "unknown");  // a payment by bank ended (0.13.0)
  } else if (t == "error") {
    rlog("the Vesopa server refused a result: %s", (const char *)(m["error"] | "?"));
  }
}

// Opens the link. The host comes from the server address (https://host[:port]).
static bool linkOpen() {
  String host = server.startsWith("https://") ? server.substring(8) : server;
  const int slash = host.indexOf('/');
  if (slash >= 0) host = host.substring(0, slash);
  uint16_t port = 443;
  const int colon = host.indexOf(':');
  if (colon >= 0) { port = host.substring(colon + 1).toInt(); host = host.substring(0, colon); }
  tls.stop();  // one TLS session at a time: the plain HTTPS one lets go of its memory first
  if (!liveLink.connect(host, port, "/api/reader/ws", cloudToken)) return false;
  linkHelloNow();
  return true;
}

// One turn of the link: what the server sent, then hello, log lines and a finished job up it.
static void linkTick() {
  liveLink.poll(onLinkText);
  // The server pings every 15 s; nothing for 45 s means the connection is gone.
  if (liveLink.connected() && millis() - liveLink.lastHeard() > 45000) liveLink.close();
  linkUp = liveLink.connected();
  if (!linkUp) return;
  // A Google Wallet phone is held on the reader: before anything else.
  if (gtState == GT_ASK) {
    JsonDocument d;
    d["t"] = "gtap";
    xSemaphoreTake(gtLock, portMAX_DELAY);
    const bool go = gtState == GT_ASK;
    if (go) {
      d["id"] = String(gtId);
      d["select"] = gtSelect;
      gtState = GT_SENT;
    }
    xSemaphoreGive(gtLock);
    if (go) sendLink(d);
  }
  if (gtState == GT_SENT) return;  // the answer is on its way
  // Vesopa Go is waiting to hear whose card is on the reader.
  if (whoState == WHO_ASK) {
    JsonDocument d;
    d["t"] = "whose";
    xSemaphoreTake(gtLock, portMAX_DELAY);
    const bool go = whoState == WHO_ASK;
    if (go) {
      d["id"] = String(whoId);
      JsonObject c = d["credential"].to<JsonObject>();
      c["type"] = whoType;
      c["value"] = whoValue;
      c["tech"] = whoTech;
      if (whoUid.length()) c["uid"] = whoUid;
      whoState = WHO_SENT;
    }
    xSemaphoreGive(gtLock);
    if (go) sendLink(d);
  }
  if (whoState == WHO_SENT) return;
  if (millis() - linkHello > 10000) linkHelloNow();
  // A Wallet card on an always-on reader: once, at once. It is only good for a short while, so it is
  // never kept for later.
  {
    static uint32_t sent = 0;
    String pass;
    bool google = false;
    uint32_t id = 0;
    {
      TapGuard g;
      if (passTapId && passTapId != sent) { id = passTapId; pass = passTap; google = passTapGoogle; }
    }
    if (id) {
      JsonDocument d;
      char idHex[9];
      snprintf(idHex, sizeof(idHex), "%08lx", (unsigned long)id);
      d["t"] = "tap";
      d["id"] = idHex;
      JsonObject c = d["credential"].to<JsonObject>();
      c["type"] = google ? "gst" : "vas";
      c["value"] = pass;
      c["tech"] = google ? "googlepass" : "applepass";
      d["ts"] = (uint32_t)time(nullptr);
      if (sendLink(d)) sent = id;
    }
  }
  // Taps, oldest first, one at a time: the next once the server has answered (or after 5 s).
  // At most three a second, inside the server's limit for the link.
  {
    static uint32_t sentId = 0, sentAt = 0;
    Tap head;
    bool have = false;
    {
      TapGuard g;
      if (tapN) { head = tapQ[0]; have = true; }
    }
    if (have && (head.id != sentId || millis() - sentAt > 5000) && millis() - sentAt >= 300) {
      JsonDocument d;
      char idHex[9];
      snprintf(idHex, sizeof(idHex), "%08lx", (unsigned long)head.id);
      d["t"] = "tap";
      d["id"] = idHex;
      JsonObject c = d["credential"].to<JsonObject>();
      if (head.flags & 4) {
        // "PICC:CMAC" (the CMAC over nothing, as NXP's example tags are set up: reader_sun.js).
        c["type"] = "sun";
        c["value"] = hexOf(head.picc, 16) + ":" + hexOf(head.mac, 8);
        c["uid"] = hexOf(head.uid, head.len);
      } else if (head.flags & 8) {
        char code[tag::CODE + 1];
        tag::unpack(head.picc, code);
        c["type"] = "tag";
        c["value"] = code;
        c["uid"] = hexOf(head.uid, head.len);
      } else {
        c["type"] = head.flags & 1 ? "phone" : "uid";
        c["value"] = hexOf(head.uid, head.len);
      }
      c["tech"] = TECHS[head.tech < sizeof(TECHS) / sizeof(*TECHS) ? head.tech : 0];
      d["ts"] = head.ts;
      if (head.flags & 2) d["queued"] = true;
      if (sendLink(d)) { sentId = head.id; sentAt = millis(); }
    }
  }
  {
    static String batch[20];
    const size_t n = takeLogs(batch, 20);
    if (n) {
      JsonDocument d;
      d["t"] = "log";
      JsonArray a = d["lines"].to<JsonArray>();
      for (size_t i = 0; i < n; i++) { a.add(batch[i]); batch[i] = String(); }
      sendLink(d);
    }
  }
  String doneId, doneBody;
  {
    Guard g;
    if (job.state == DONE && job.fromCloud && !job.reported) { doneId = job.id; doneBody = job.result; }
  }
  if (doneId.length()) {
    JsonDocument d;
    deserializeJson(d, doneBody);
    d["t"] = "result";
    d["id"] = doneId;
    if (sendLink(d)) { Guard g; job.reported = true; }
  }
}

// Nothing in hand: no card awaited, no result still to send, nobody waiting for a tap's answer.
// Marks the reader as updating in the same breath, so no job can start in between.
static bool otaBegin() {
  if (liveTapId) return false;
  Guard g;
  if (job.state == WAITING || (job.state == DONE && job.fromCloud && !job.reported)) return false;
  // A result Go fetches itself over the Wi-Fi: it has a while to do so.
  if (job.state == DONE && !job.fromCloud && millis() - job.started < JOB_MS + 30000) return false;
  updating = true;
  return true;
}

// Downloads the offered version into the other slot, checks it and restarts into it. Returns only
// when it did not work: the version running now was never touched.
static void otaRun() {
  const String version = otaVersion;
  otaWaiting = false;
  rlog("updating from %s to %s (%lu KB): do not unplug the reader", FW_VERSION, version.c_str(), (unsigned long)(otaSize / 1024));
  if (liveLink.connected()) linkTick();  // the log lines first
  liveLink.close();
  linkUp = false;
  linkWasOpen = false;
  linkRetryAt = millis();

  String why;
  bool retry = true;
  const uint32_t started = millis();
  uint8_t *buf = (uint8_t *)malloc(4096);
  mbedtls_md_context_t md;
  mbedtls_md_init(&md);
  if (!buf || mbedtls_md_setup(&md, mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), 0) || mbedtls_md_starts(&md)) {
    why = "Not enough memory to update";
  } else {
    // A connection that breaks off is taken up where it stopped (0.12.1): far from the server the whole
    // file takes minutes, and starting again each time might never finish.
    uint32_t got = 0;
    int told = 0;
    bool begun = false;
    for (int go = 0; go < 15 && got < otaSize && !why.length() && millis() - started < 20 * 60 * 1000; go++) {
      if (go) {
        rlog("update: the connection broke off at %lu KB, going on from there", (unsigned long)(got / 1024));
        tls.stop();
        delay(go < 5 ? go * 1000 : 5000);
        for (int i = 0; i < 60 && WiFi.status() != WL_CONNECTED; i++) delay(500);
      }
      HTTPClient http;
      http.setReuse(false);
      http.setTimeout(20000);
      http.setConnectTimeout(8000);
      if (!http.begin(tls, server + "/api/reader/firmware/" + version)) continue;
      http.addHeader("Authorization", "Bearer " + cloudToken);
      if (got) http.addHeader("Range", "bytes=" + String(got) + "-");
      const int code = http.GET();
      if (code <= 0 || code == 502 || code == 503 || code == 504) { http.end(); continue; }  // not there just now
      if (code != (got ? 206 : 200)) {
        why = "The download did not start (" + String(code) + ")";
      } else if (http.getSize() != (int)(otaSize - got)) {
        why = "The download is not the size it should be";
      } else if (!begun && !Update.begin(otaSize, U_FLASH)) {
        why = String("Could not prepare the memory: ") + Update.errorString();
        retry = false;
      } else {
        begun = true;
        auto *in = http.getStreamPtr();
        uint32_t heard = millis();
        while (got < otaSize) {
          const int ready = in->available();
          if (ready <= 0) {
            if (!in->connected() || millis() - heard > 15000) break;
            delay(5);
            continue;
          }
          const size_t want = min((size_t)min((uint32_t)4096, otaSize - got), (size_t)ready);
          const int n = in->read(buf, want);
          if (n <= 0) { delay(5); if (millis() - heard > 15000) break; continue; }
          mbedtls_md_update(&md, buf, n);
          if (Update.write(buf, n) != (size_t)n) { why = String("Could not write the memory: ") + Update.errorString(); break; }
          got += n;
          heard = millis();
          if ((int)(got * 4ULL / otaSize) > told) { told = got * 4ULL / otaSize; rlog("update: %d%%", told * 25); }
          delay(1);
        }
      }
      http.end();
    }
    if (!why.length() && got < otaSize) why = begun ? "The download stopped part way" : "Could not reach the Vesopa server";
    if (!begun) {
      // nothing was written
    } else {
      if (!why.length()) {
        uint8_t sum[32];
        mbedtls_md_finish(&md, sum);
        String hex = hexOf(sum, sizeof(sum));
        hex.toLowerCase();
        if (hex != otaSha) why = "The downloaded file was damaged";
      }
      // Until end(), the new slot cannot start: the old version stays the one to boot.
      if (why.length()) {
        Update.abort();
      } else {
        prefs.putString("otaTo", version);
        if (Update.end()) {
          rlog("update written and checked in %lu s: restarting into %s", (unsigned long)((millis() - started) / 1000), version.c_str());
          Serial.flush();
          delay(300);
          ESP.restart();
        }
        prefs.remove("otaTo");
        why = String("The new version was refused: ") + Update.errorString();
        retry = false;
      }
    }
  }
  mbedtls_md_free(&md);
  free(buf);
  tls.stop();
  otaFail(retry, why);
  updating = false;
}

static void cloudTask(void *) {
  tls.setCACert(VESOPA_ROOTS);
  liveLink.setCACert(VESOPA_ROOTS);
  uint32_t lastHello = 0;
  for (;;) {
    if (WiFi.status() != WL_CONNECTED) { cloudOk = false; delay(2000); continue; }
    // 0.9.1: wait for the clock (NTP) before the first call, at most 15 s. Without Bluetooth the
    // first call came while SNTP was still looking up its server, and lwIP's DNS ran SNTP's answer
    // in this task without the core lock: "assert failed: udp_new_ip_type ... Required to lock
    // TCPIP core functionality!" and a restart (bench 2026-12-18).
    static bool clockWaited = false;
    if (!clockWaited) {
      const uint32_t since = millis();
      while (time(nullptr) < 1700000000 && millis() - since < 15000) delay(250);
      clockWaited = true;
    }
    String reply;
    // A pairing code typed in over USB (or sent over Bluetooth): join that venue.
    if (pendingClaim.length()) {
      if (!bleOffForServer()) { delay(500); continue; }
      const String code = pendingClaim;
      pendingClaim = "";
      prefs.remove("claim");
      JsonDocument d;
      d["code"] = code;
      d["reader_id"] = readerId;
      d["name"] = readerName;
      String body;
      serializeJson(d, body);
      HTTPClient http;
      http.setTimeout(10000);
      int code2 = -1;
      if (http.begin(tls, server + "/api/reader/claim")) {
        http.addHeader("Content-Type", "application/json");
        code2 = http.POST(body);
        reply = code2 > 0 ? http.getString() : "";
        http.end();
      }
      JsonDocument r;
      if (code2 == 200 && !deserializeJson(r, reply) && (r["token"] | "")[0]) {
        cloudToken = r["token"] | "";
        prefs.putString("token", cloudToken);
        infoDirty = true;
        rlog("paired with the venue by code: the back office can see this reader now");
      } else {
        rlog("pairing code refused (%d): get a new code in the back office, Devices, Vesopa Readers", code2);
      }
      continue;
    }
    if (!cloudToken.length()) { cloudOk = false; if (liveLink.connected()) liveLink.close(); delay(1000); continue; }
    if (!bleOffForServer()) { delay(500); continue; }
    if (otaWaiting && otaBegin()) { otaRun(); continue; }
    // The live link first.
    if (!liveLink.connected() && (int32_t)(millis() - linkRetryAt) >= 0) {
      if (linkOpen()) {
        linkBackoff = 2000;
        linkLastFail = 0;
        if (!linkWasOpen) rlog("live link to the Vesopa server open (TLS): jobs arrive at once");
        linkWasOpen = true;
        otaProved();  // the server took the token and answered over TLS
      } else {
        const int st = liveLink.lastStatus();
        if (st != linkLastFail) {
          if (st == 401) rlog("the Vesopa server no longer knows this reader: pair it again (Vesopa Go, or a code from the back office)");
          else rlog("live link not open (%d): asking the Vesopa server every few seconds instead", st);
          linkLastFail = st;
        }
        linkWasOpen = false;
        linkRetryAt = millis() + linkBackoff;
        linkBackoff = linkBackoff < 60000 ? linkBackoff * 2 : 60000;
      }
    }
    if (liveLink.connected()) {
      cloudOk = true;
      linkTick();
      if (!liveLink.connected()) {
        rlog("live link closed: opening it again");
        linkWasOpen = false;
        cloudOk = false;
        linkRetryAt = millis() + 1000;
      }
      delay(gtState == GT_IDLE && whoState == WHO_IDLE ? 10 : 1);  // a phone on the reader is waiting for the server
      continue;
    }
    if (millis() - lastHello > 10000 || lastHello == 0) {
      JsonDocument d;
      d["fw"] = FW_VERSION;
      d["ip"] = WiFi.localIP().toString();
      d["port"] = LOCAL_PORT;
      d["passes"] = 1;
      aboutMe(d);
      otaHello(d);
      String body;
      serializeJson(d, body);
      const int code = cloudCall("POST", "/api/reader/hello", body, reply, 10000);
      cloudOk = code == 200;
      lastHello = millis();
      if (code == 200) {
        otaProved();
        otaError = "";
        JsonDocument r;
        if (!deserializeJson(r, reply)) {
          if (r["update"].is<JsonObject>()) takeOffer(r["update"]);
          if (r["config"].is<JsonObject>()) takePasses(r["config"]["passes"].as<JsonArray>());
          for (JsonVariant c : r["cancel"].as<JsonArray>()) if (job.id == c.as<String>() && job.state == WAITING) job.cancel = true;
        }
      } else if (code == 401) {
        rlog("the Vesopa server no longer knows this reader: pair it again (Vesopa Go, or a code from the back office)");
      }
    }
    // The log, for the back office's live view.
    {
      static String batch[20];
      const size_t n = takeLogs(batch, 20);
      if (n) {
        JsonDocument d;
        JsonArray a = d["lines"].to<JsonArray>();
        for (size_t i = 0; i < n; i++) { a.add(batch[i]); batch[i] = String(); }
        String body;
        serializeJson(d, body);
        cloudCall("POST", "/api/reader/logs", body, reply, 10000);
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
    const int code = cloudCall("GET", "/api/reader/jobs?wait=5", "", reply, 10000);
    if (code == 200) {
      cloudOk = true;
      JsonDocument r;
      if (!deserializeJson(r, reply) && r["job"].is<JsonObject>()) {
        JsonObject j = r["job"];
        const String id = j["id"] | "";
        if (!startJob(id, j["kind"] | "pay", j["amount_minor"] | 0, j["currency"] | "GBP", true, j["purpose"] | "", j["prompt"] | "", j["url"] | "", j["replace"] | false)) {
          String b = String("{\"status\":\"error\",\"message\":\"") + busyText() + "\"}";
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
  // The Wi-Fi does not doze between packets (0.12.1): a reader is plugged in, and dozing made every answer
  // to Vesopa Go wait 80 ms or more and lost some. With Bluetooth on it must doze: the two share the radio.
  WiFi.setSleep(bleOn ? WIFI_PS_MIN_MODEM : WIFI_PS_NONE);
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
static volatile bool scanAsked = false;
static volatile bool newKeysAsked = false;

static String infoJson() {
  JsonDocument d;
  d["id"] = readerId;
  d["name"] = readerName;
  d["fw"] = FW_VERSION;
  d["wifi"] = wifiState;
  d["ssid"] = ssid;
  if (wifiState == "online") d["ip"] = WiFi.localIP().toString();
  d["port"] = LOCAL_PORT;
  d["paired"] = localKey.length() > 0;   // has a pairing key from a Go device
  d["venue"] = cloudToken.length() > 0;  // joined a venue (from Go or a back-office code)
  d["pn532"] = pn532Ok;
  d["cloud"] = (bool)cloudOk;
  // Bluetooth set-up encryption (0.5.0): this connection's X25519 public key, and whether Go's
  // hello has made the key. Secrets are taken only sealed with it.
  const String pk = blesec::publicKey();
  if (pk.length()) d["pk"] = pk;
  d["sec"] = blesec::ready();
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

// One set-up message, from Bluetooth or from the USB serial monitor. Over USB
// (someone with the reader in their hands) no pairing key is asked for.
static void handleConfig(const String &msg, bool usb = false) {
  JsonDocument d;
  if (deserializeJson(d, msg)) {
    if (usb) rlog("not understood: send one line of JSON, e.g. {\"op\":\"info\"}");
    else rlog("Bluetooth set-up message not understood (%u bytes): refused", (unsigned)msg.length());
    return;
  }
  String op = d["op"] | "";
  if (op == "scan") { scanAsked = true; return; }
  if (!usb && op == "hello") {
    rlog(blesec::hello(d["pk"] | "") ? "Bluetooth set-up encrypted" : "Bluetooth hello refused: not a key");
    infoDirty = true;
    return;
  }
  if (!usb && op == "sealed") {
    String inner;
    if (!blesec::open(readerId, d["n"] | "", d["c"] | "", inner)) {
      rlog("Bluetooth set-up refused: not sealed for this connection");
      return;
    }
    d.clear();
    const bool bad = deserializeJson(d, inner) || !blesec::acceptSeq(d["seq"] | 0u);
    // The clear text held the Wi-Fi password or the pairing key: wipe it.
    for (size_t i = 0; i < inner.length(); i++) inner.setCharAt(i, ' ');
    if (bad) {
      rlog("Bluetooth set-up refused: replayed or not JSON");
      return;
    }
    op = d["op"] | "";
    rlog("encrypted set-up message: %s", op.c_str());
  } else if (!usb && (op == "wifi" || op == "pair" || op == "forget")) {
    // 0.5.0: no secret over Bluetooth in the clear. Vesopa Go 1.2.81 or later seals it.
    rlog("set-up refused: not encrypted (update Vesopa Go to 1.2.81 or later)");
    infoDirty = true;
    return;
  }
  if (op == "info") { Serial.println(infoJson()); return; }
  if (op == "hunt" && usb) { huntUntil = (millis() + 600000) | 1; rlog("hunt: on for ten minutes, the blue light shows what is seen"); return; }
  if (op == "claim") {
    const String code = d["code"] | "";
    if (code.length() != 6) { rlog("a pairing code has 6 digits"); return; }
    const String s = d["server"] | "";
    if (s.startsWith("https://")) server = s, prefs.putString("server", server);
    pendingClaim = code;
    prefs.putString("claim", code);  // kept over a restart (0.6.1)
    rlog(WiFi.status() == WL_CONNECTED ? "pairing with the code now" : "pairing code kept: it is sent once the reader is on the Wi-Fi");
    return;
  }
  // Once paired, only the Go device holding the reader's key may change it: it proves that inside
  // the sealed message without sending the key (0.6.0), so it can give the reader a new Wi-Fi
  // without a reset.
  if (!usb && localKey.length() && !blesec::proofOk(localKey, d["proof"] | "")) {
    rlog("set-up refused: paired to another device (hold BOOT 5 s to reset)");
    infoDirty = true;
    return;
  }
  if (op == "wifi") {
    ssid = d["ssid"] | "";
    wifiPass = d["pass"] | "";
    rlog("joining Wi-Fi %s", ssid.c_str());
    save();
    bleHold(30000);  // Go reads INFO until the reader is on the new Wi-Fi (0.6.1)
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
    lan::setPairingKey(localKey);
    bleHold(15000);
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
  void onConnect(BLEServer *) override {
    bleBuffer = "";
    bleClient = true;
    bleUsed = true;
    bleHold(60000);  // a set-up takes a minute at most: don't switch off under it (0.6.1)
    newKeysAsked = true;  // a fresh X25519 key pair for this connection, made in bleTick()
  }
  void onDisconnect(BLEServer *) override {
    bleClient = false;
    blesec::endConnection();
    if (!bleOffAsked) BLEDevice::startAdvertising();
  }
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
  bleOn = true;
}

static void bleTick() {
  // A phone that has just paired over Bluetooth reads INFO for "paired" (up to 20 s): wait until it
  // lets go, or 15 s, before switching Bluetooth off.
  if (bleOffAsked && bleOn && (!bleClient || (int32_t)(millis() - bleHoldUntil) > 0)) {
    blesec::endConnection();
    if (bleUsed) {
      rlog("Bluetooth set-up done: restarting so the reader can reach the Vesopa server securely");
      Serial.flush();
      delay(200);
      ESP.restart();
    }
    if (ssid.length() && cloudToken.length()) {
      // Set up: restart rather than switch Bluetooth off in this boot, so the next boot starts
      // without it and TLS gets an unbroken block of memory (0.9.1).
      rlog("back on the Wi-Fi: restarting without Bluetooth so the reader can reach the Vesopa server securely");
      Serial.flush();
      delay(200);
      ESP.restart();
    }
    BLEDevice::deinit(false);
    bleOn = false;
    bleOffAsked = false;
    rlog("Bluetooth off: on Wi-Fi and the Vesopa server now (hold BOOT 5 s to set up again)");
    return;
  }
  if (!bleOn) return;
  if (newKeysAsked) {
    newKeysAsked = false;
    blesec::newConnection();
    infoDirty = true;
  }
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
  lan::setPairingKey(localKey);
  readerName = prefs.getString("name", "Vesopa Reader");
  server = prefs.getString("server", DEFAULT_SERVER);
  pendingClaim = prefs.getString("claim", "");
  tapLock = xSemaphoreCreateMutex();
  role = prefs.getUChar("role", ROLE_TILL) % 4;
  {
    const int pin = prefs.getChar("buzz", -1);
    if (buzzerPinOk(pin)) { pinMode(pin, OUTPUT); digitalWrite(pin, LOW); buzzPin = pin; }
  }
  {
    // Taps kept while the server could not be reached, from before a restart.
    const size_t bytes = prefs.isKey("taps2") ? prefs.getBytesLength("taps2") : 0;
    if (bytes && bytes % sizeof(Tap) == 0 && bytes <= sizeof(tapQ)) {
      prefs.getBytes("taps2", tapQ, bytes);
      tapN = bytes / sizeof(Tap);
    }
  }

  for (int i = 0; i < 3 && !(pn532Ok = pn532::begin(PIN_SDA, PIN_SCL)); i++) delay(100);
  if (!pn532Ok) rlog("NFC board: %s", pn532::there() ? "it answers its address but not a question" : "nothing answers: no power, or a loose wire (VCC 3V3, GND, SDA 22, SCL 21)");
  rlog("Vesopa Reader %s, firmware %s, PN532 %s", readerId.c_str(), FW_VERSION, pn532Ok ? "found" : "NOT FOUND (check DIP 1 ON 2 OFF, SDA 22, SCL 21)");
  if (role != ROLE_TILL) rlog("role: %s, %u tap(s) waiting to be sent%s", ROLE_NAMES[role], (unsigned)tapN, buzzPin >= 0 ? ", buzzer on" : "");
  {
    // Just updated? Running the new version: it has 5 minutes to reach the server. Running the old
    // one: the new one crashed, restarted or never got there, and the chip went back.
    const String to = prefs.isKey("otaTo") ? prefs.getString("otaTo", "") : String();
    esp_ota_img_states_t st = ESP_OTA_IMG_UNDEFINED;
    esp_ota_get_state_partition(esp_ota_get_running_partition(), &st);
    otaProving = st == ESP_OTA_IMG_PENDING_VERIFY;
    if (otaProving) rlog("new firmware (%s): kept once it reaches the Vesopa server, else the old one comes back", FW_MARK);
    else if (to.length()) {
      prefs.remove("otaTo");
      if (to != FW_VERSION) otaFail(false, "Version " + to + " did not reach the Vesopa server, so the reader went back to " FW_VERSION);
    }
  }
  rlog("serial commands (one line of JSON, 115200 baud): {\"op\":\"wifi\",\"ssid\":\"...\",\"pass\":\"...\"}  {\"op\":\"claim\",\"code\":\"123456\"}  {\"op\":\"info\"}");

  const bool bleWindow = bleNextBoot == BLE_WINDOW_BOOT;
  const bool bleAsked = bleNextBoot == BLE_NEXT_BOOT || bleWindow;
  bleNextBoot = 0;
  if (bleWindow) {
    bleWindowUntil = (millis() + BLE_WINDOW_MS) | 1;
    rlog("BOOT pressed: Bluetooth on for 3 minutes so Vesopa Go can find and connect the reader (the Vesopa server waits until then)");
  }
  if (ssid.length() && cloudToken.length() && !bleAsked) {
    esp_bt_controller_mem_release(ESP_BT_MODE_BTDM);  // Bluetooth is not started in this boot: free its memory
    rlog("set up: Bluetooth stays off (hold BOOT 5 s to set up again)");
  } else {
    setupBle();
  }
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
      rlog("on Wi-Fi %s at %s (signal %d dBm)", ssid.c_str(), WiFi.localIP().toString().c_str(), WiFi.RSSI());
      static bool webUp = false;
      if (!webUp) {
        setupWeb();
        webUp = true;
        xTaskCreatePinnedToCore(webTask, "web", 8192, nullptr, 1, nullptr, 1);
      }
      startMdns();
    } else if (ssid.length()) {
      if (wifiState == "online") connectingSince = millis();
      wifiState = st == WL_CONNECT_FAILED || st == WL_NO_SSID_AVAIL ? "failed" : "connecting";
      if (mdnsUp) { MDNS.end(); mdnsUp = false; }
    }
    infoDirty = true;
  }
  if (st == WL_CONNECTED) startMdns();
  else if (ssid.length() && millis() - connectingSince > 30000) { connectingSince = millis(); WiFi.reconnect(); }

  // Off the Wi-Fi for 90 s (0.6.0, owner: "always connect to the last connected wifi and if not
  // connected then use the BLE"): Bluetooth comes back on so Vesopa Go can find the reader and give
  // it a Wi-Fi, while the reader keeps trying the last one. The venue and the pairing are kept; once
  // it is back online, Bluetooth goes off again before the next call to the server.
  // (0.6.1: the start is kept with a flag; "millis() | 1" could be one ms ahead of millis(), and the
  // unsigned difference then fired at once.)
  static uint32_t offlineSince = 0;
  static bool offline = false;
  if (st == WL_CONNECTED || !ssid.length()) {
    offline = false;
  } else {
    if (!offline) { offline = true; offlineSince = millis(); }
    if (!bleOn && (int32_t)(millis() - offlineSince) > 90000) {
      // Bluetooth cannot be started again in a boot that switched it off: Bluedroid panics
      // (OBEX_Deinit in BTE_InitStack, bench 2026-12-08 on 0.6.1). A restart brings it up the
      // way every boot does, and it stays on while the Wi-Fi is away (0.6.2).
      rlog("Wi-Fi %s not reachable for 90 s: restarting with Bluetooth on, so Vesopa Go can reconnect the reader (still trying the Wi-Fi)", ssid.c_str());
      bleNextBoot = BLE_NEXT_BOOT;
      Serial.flush();
      delay(200);
      ESP.restart();
    }
  }

  // A new version that has not reached the server in 5 minutes: the old one again.
  if (otaProving && millis() > OTA_PROVE_MS) {
    rlog("firmware %s has not reached the Vesopa server in 5 minutes: going back to the version before", FW_VERSION);
    Serial.flush();
    delay(200);
    esp_ota_mark_app_invalid_rollback_and_reboot();
    otaProving = false;  // nothing to go back to
  }

  // BOOT held 5 seconds: back to the box. A short press (0.9.2): Bluetooth on for 3 minutes.
  static uint32_t bootDown = 0;
  if (digitalRead(PIN_BOOT) == LOW) {
    if (!bootDown) bootDown = millis() | 1;
    else if (millis() - bootDown > 5000) { rlog("reset: Wi-Fi and pairing forgotten"); prefs.clear(); delay(200); ESP.restart(); }
  } else {
    if (bootDown) {
      const uint32_t held = millis() - bootDown;
      if (held >= 50 && held < 2000) {
        if (bleOn) {
          if (bleWindowUntil) bleWindowUntil = (millis() + BLE_WINDOW_MS) | 1;
          rlog("BOOT pressed: Bluetooth is already on%s", bleWindowUntil ? " (3 more minutes)" : "");
        } else {
          rlog("BOOT pressed: restarting with Bluetooth on for 3 minutes so Vesopa Go can find the reader");
          bleNextBoot = BLE_WINDOW_BOOT;
          Serial.flush();
          delay(200);
          ESP.restart();
        }
      }
    }
    bootDown = 0;
  }
  // The BOOT window is over: back to the server (bleOffForServer now lets Bluetooth go).
  if (bleWindowUntil && (int32_t)(millis() - bleWindowUntil) >= 0) {
    bleWindowUntil = 0;
    rlog("Bluetooth window over");
  }

  // Set-up typed into the serial monitor: one line of JSON.
  static String serialLine;
  while (Serial.available()) {
    const char c = (char)Serial.read();
    if (c == '\n' || c == '\r') {
      serialLine.trim();
      if (serialLine.startsWith("{")) handleConfig(serialLine, true);
      serialLine = "";
    } else if (serialLine.length() < 600) {
      serialLine += c;
    }
  }

  // The NFC board did not answer when the reader started: asked again every five seconds, so a wire put
  // back or a chip that has come to its senses needs no restart (0.12.4).
  static uint32_t boardAt = 0;
  if (pn532Ok && pn532::deaf > 12) {
    pn532Ok = false;
    boardAt = millis();
    rlog("NFC board: it has stopped answering. If it does not come back in a minute, unplug the reader for ten seconds");
  }
  if (!pn532Ok && millis() - boardAt > 5000) {
    boardAt = millis();
    if (pn532::begin(PIN_SDA, PIN_SCL)) {
      pn532Ok = true;
      pn532::deaf = 0;
      asking = false;
      ear = 0;
      rlog("NFC board: found again");
    }
  }
  huntTick();
  cardTick();
  roleTick();
  bleTick();
  beepTick();
  ledTick();
  delay(5);
}
