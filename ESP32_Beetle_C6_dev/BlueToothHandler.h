#ifndef BLUETOOTH_HANDLER_H
#define BLUETOOTH_HANDLER_H

// ESP32 Arduino core 4.x BLE library ONLY. Include nothing but <BLE.h>:
// ArduinoBLE (the UNO R4 library) has headers with the same names
// (BLEDevice.h, BLECharacteristic.h, ...) and must never be picked here.
#include <Arduino.h>
#include <BLE.h>

#define SERVICE_UUID "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
#define CHARACTERISTIC_UUID_RX "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
#define CHARACTERISTIC_UUID_TX "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"

class BluetoothHandler {
public:
  void begin(const char* deviceName);
  void sendMessage(const String& message);
  String readMessage();  // the next command from the phone, "" if none
  bool isDeviceConnected();
  bool isSubscribed();  // the phone listens to TX (it gets the punches)

private:
  BLEServer server;
  BLECharacteristic txCharacteristic;
  BLECharacteristic rxCharacteristic;
  // Commands wait here until loop() takes them: the phone may write several
  // in a row (#19: settings, join, resend), and the BLE task that receives
  // them is not the loop() task. One write is at most MTU - 3 = 244 bytes.
  static const int MAX_MESSAGE = 245;
  static const int MESSAGE_QUEUE_LENGTH = 8;
  QueueHandle_t messageQueue = nullptr;
};

#endif  // BLUETOOTH_HANDLER_H
