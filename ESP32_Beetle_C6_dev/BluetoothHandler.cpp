#include "BluetoothHandler.h"

static const BLEUUID SERVICE_BLE_UUID(SERVICE_UUID);
static const BLEUUID RX_BLE_UUID(CHARACTERISTIC_UUID_RX);
static const BLEUUID TX_BLE_UUID(CHARACTERISTIC_UUID_TX);

void BluetoothHandler::begin(const char* deviceName) {
  // Initialize BLE with the given device name.
  BTStatus status = BLE.begin(deviceName);
  if (!status) {
    Serial.printf("BLE init failed: %s\n", status.toString());
  }
  Serial.printf("BLE stack: %s\n", BLE.getStackName());

  // Set MTU to a value more compatible with Android devices.
  BLE.setMTU(247);

  server = BLE.createServer();
  server.onConnect([](BLEServer& s, const BLEConnInfo& conn) {
    Serial.println("Device connected. Total connections: " + String(s.getConnectedCount()));
  });
  server.onDisconnect([](BLEServer& s, const BLEConnInfo& conn, uint8_t reason) {
    Serial.printf("Device disconnected (reason 0x%02X). Remaining connections: %u\n",
                  reason, (unsigned)s.getConnectedCount());
  });
  server.advertiseOnDisconnect(true);  // advertise again after a disconnect

  BLEService service = server.createService(SERVICE_BLE_UUID);

  // TX: notify only (the CCCD / 0x2902 descriptor is created automatically).
  txCharacteristic = service.createCharacteristic(
    TX_BLE_UUID, BLEProperty::Notify, BLEPermission::None);

  // RX: the phone writes commands here.
  rxCharacteristic = service.createCharacteristic(
    RX_BLE_UUID, BLEProperty::Write | BLEProperty::Read, BLEPermission::ReadWriteOpen);
  messageQueue = xQueueCreate(MESSAGE_QUEUE_LENGTH, MAX_MESSAGE);
  rxCharacteristic.onWrite([this](BLECharacteristic& c, const BLEConnInfo& conn) {
    String message = c.getStringValue();
    message.trim();
    char slot[MAX_MESSAGE] = {};
    strncpy(slot, message.c_str(), MAX_MESSAGE - 1);
    // Never wait in the BLE task: a full queue drops the command (logged).
    if (xQueueSend(messageQueue, slot, 0) != pdTRUE) {
      Serial.println("Command queue full, dropped: " + message);
      return;
    }
    Serial.println("Received message: " + message);
  });

  status = server.start();  // commits the GATT database (required in 4.x)
  if (!status) {
    Serial.printf("GATT server start failed: %s\n", status.toString());
  }

  // Enable scan response to include the device name.
  BLE.getAdvertising().setScanResponse(true);
  BLE.startAdvertising();
  Serial.println("Waiting for client connections...");
}

void BluetoothHandler::sendMessage(const String& message) {
  txCharacteristic.setValue(message);
  txCharacteristic.notify();
  Serial.println("Sent Message: " + message);  // Print the message that is sending in terminal
}

String BluetoothHandler::readMessage() {
  char slot[MAX_MESSAGE];
  if (messageQueue == nullptr || xQueueReceive(messageQueue, slot, 0) != pdTRUE) {
    return "";
  }
  return String(slot);
}

bool BluetoothHandler::isDeviceConnected() {
  return server.getConnectedCount() > 0;
}

bool BluetoothHandler::isSubscribed() {
  return txCharacteristic.getSubscribedCount() > 0;
}
