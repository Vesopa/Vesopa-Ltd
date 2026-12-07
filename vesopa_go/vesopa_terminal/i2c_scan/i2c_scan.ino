// I2C scanner for ESP32 + PN532 (SDA=GPIO21, SCL=GPIO22). PN532 should show at 0x24.
#include <Wire.h>

void setup() {
  Serial.begin(115200);
  delay(500);
  Wire.begin(21, 22);
}

void scan(int sda, int scl) {
  Wire.end(); Wire.begin(sda, scl);
  int found = 0;
  Serial.printf("Scanning I2C (SDA=%d, SCL=%d)...\n", sda, scl);
  for (uint8_t addr = 1; addr < 127; addr++) {
    Wire.beginTransmission(addr);
    if (Wire.endTransmission() == 0) {
      Serial.printf("  Found device at 0x%02X%s\n", addr, addr == 0x24 ? "  <-- PN532" : "");
      found++;
    }
  }
  if (!found) Serial.println("  No I2C devices found");
}

void loop() {
  scan(21, 22);
  scan(22, 21);
  delay(3000);
}
