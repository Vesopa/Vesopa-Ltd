# Vesopa terminal (ESP32 + PN532 NFC reader)

Arduino sketches for an ESP32 (ESP-32S, 30-pin, ESP32-D0WD-V3) reading NFC
cards and tags through a PN532 V3 module over I2C.

## Wiring (as built and tested, 2026-12-08)

| PN532 | ESP32 |
| --- | --- |
| VCC | 3V3 |
| GND | GND |
| SDA | D22 (GPIO22) |
| SCL | D21 (GPIO21) |

SDA and SCL are the reverse of the usual ESP32 pins (SDA=21, SCL=22); the
sketches use `SDA_PIN 22` / `SCL_PIN 21` to match. Swap the two wires and the
two defines together if you rewire.

PN532 DIP switch for I2C: switch 1 ON, switch 2 OFF (the board's own table:
HSU 0 0, I2C 1 0, SPI 0 1). The module reads the switch at power-up, so unplug
and replug after changing it.

## Sketches

- `i2c_scan/` scans the bus with both pin orders; the PN532 answers at 0x24.
- `pn532_test/` prints the PN532 firmware version (1.6 on this module), then
  the UID of each ISO14443A card or tag held over it.

Board: `esp32:esp32:esp32` (esp32 core 3.3.12). Library: Adafruit PN532.
Serial monitor at 115200 baud.

Tested: a tag read as `C5 D2 74 8E` and a card as `AB AB C7 7E`.

The PN532 reads card and tag IDs (access control, loyalty, prepaid tokens). It
cannot take bank card payments: those need a certified payment terminal.
