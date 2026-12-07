// PN532 (I2C) self-test: prints firmware version, then UIDs of tapped cards.
#include <Wire.h>
#include <Adafruit_PN532.h>

#define SDA_PIN 22  // wired: ESP32 D22 -> PN532 SDA
#define SCL_PIN 21  // wired: ESP32 D21 -> PN532 SCL
Adafruit_PN532 nfc(-1, -1, &Wire);  // no IRQ/RESET pins wired

bool ready = false;

void setup() {
  Serial.begin(115200);
  delay(500);
  Wire.begin(SDA_PIN, SCL_PIN);
  nfc.begin();
}

void loop() {
  if (!ready) {
    uint32_t v = nfc.getFirmwareVersion();
    if (!v) { Serial.println("PN532 not found - check wiring/DIP switch"); delay(2000); return; }
    Serial.printf("Found PN5%02X, firmware %d.%d\n", (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF);
    nfc.SAMConfig();
    Serial.println("Tap a card...");
    ready = true;
  }
  uint8_t uid[7], len;
  if (nfc.readPassiveTargetID(PN532_MIFARE_ISO14443A, uid, &len, 500)) {
    Serial.print("Card UID:");
    for (uint8_t i = 0; i < len; i++) Serial.printf(" %02X", uid[i]);
    Serial.println();
    delay(1000);
  }
}
