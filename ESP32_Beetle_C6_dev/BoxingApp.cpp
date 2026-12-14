#include "BoxingApp.h"
#include <ArduinoJson.h>
#include <esp_mac.h>           // esp_read_mac: the Bluetooth MAC, without starting BLE
#include "MacDevicesConfig.h"  // mac address store header

String DEVICE_NAME = "";  // Global variable for device name

BoxingApp::BoxingApp()
  : startReading(false),
    roundTime(180000),
    breakTime(60000),
    fsrSensitivity(800),
    fsrThreshold(200),
    isPaused(false),
    elapsedTime(0),
    command(0),
    roundActive(false),
    lastSentPunch(""),
    duplicatePunchCount(0),  // Initialize duplicate counter
    resendFrom(0),
    resendNext(0),
    resendTo(0),
    lastResendMs(0)
{
  bluetoothHandler = new BluetoothHandler();
  // fsrHandler = new FSRPunchDetector(6, fsrSensitivity);
  // new: watch pins 4, 5, and 6
  fsrHandler = new FSRPunchDetector({ 4, 5, 6 },
                                    fsrSensitivity,
                                    fsrThreshold);

  timeHandler = new TimeHandler();
}

void BoxingApp::setup() {
  Serial.begin(115200);

  // Read the Bluetooth MAC (the BLE public address) to know which boxer this is.
  uint8_t mac[6];
  esp_read_mac(mac, ESP_MAC_BT);
  char macText[18];
  snprintf(macText, sizeof(macText), "%02x:%02x:%02x:%02x:%02x:%02x",
           mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);
  String bleAddress = macText;
  Serial.print("BLE Address: ");
  Serial.println(bleAddress.c_str());

  // Default device name; adjust as needed by checking your MAC lists
  DEVICE_NAME = "UnknownDevice";
  for (int i = 0; i < NUM_BLUEBOXER_MACS; i++) {
    if (bleAddress.equalsIgnoreCase(BLUEBOXER_MACS[i])) {
      DEVICE_NAME = "BlueBoxer";
      break;
    }
  }
  if (DEVICE_NAME.equals("UnknownDevice")) {
    for (int i = 0; i < NUM_REDBOXER_MACS; i++) {
      if (bleAddress.equalsIgnoreCase(REDBOXER_MACS[i])) {
        DEVICE_NAME = "RedBoxer";
        break;
      }
    }
  }

  DEVICE_NAME.trim();  // Remove extra spaces

  bluetoothHandler->begin(DEVICE_NAME.c_str());  // Start BLE with your device name
  Serial.println("BLE address after start: " + BLE.getAddress().toString());
  fsrHandler->setup();
  Serial.print(DEVICE_NAME);
  Serial.print(" BLE Device is Ready  ");
  Serial.println("BoxingApp is ready... ");
  Serial.println("Waiting for client connections...");
}


void BoxingApp::loop() {
  handleCommands();
  handleResend();  // also in a break: the phone may ask after the round ended

  // If the round is active and not paused, check for punches
  if (roundActive && !isPaused) {
    if (fsrHandler->checkPunch()) {
      sendPunchData();  // Process and send punch data
    }

    // End the round when time elapses
    if (timeHandler->getElapsedMilliseconds() >= roundTime) {
      Serial.println("Round complete.");
      roundActive = false;
      bluetoothHandler->sendMessage("{\"RoundState\":\"Completed\"}");
      timeHandler->reset();
    }
  }
}

void BoxingApp::handleCommands() {
  String incomingMessage = bluetoothHandler->readMessage();
  if (incomingMessage.length() > 0) {

    StaticJsonDocument<256> jsonDoc;
    DeserializationError error = deserializeJson(jsonDoc, incomingMessage);
    if (error) {
      Serial.print("JSON Parsing Failed: ");
      Serial.println(error.c_str());
      return;
    }

    // Handle sensor settings update
    if (jsonDoc.containsKey("SensorSettings")) {
      JsonObject settings = jsonDoc["SensorSettings"];
      fsrSensitivity = settings["FsrSensitivity"];
      fsrThreshold = settings["FsrThreshold"];
      roundTime = settings["RoundTime"];
      breakTime = settings["BreakTime"];
      fsrHandler->setSensitivity(fsrSensitivity);
      fsrHandler->setThreshold(fsrThreshold);
      // Serial.println("Sensor settings updated.");
      // Serial.println(fsrHandler->getSensitivity());
      // Serial.println(fsrHandler->getThreshold());
      bluetoothHandler->sendMessage("{\"RoundState\":\"Settings Updated\"}");
      bluetoothHandler->clearMessage();
    }

    // The phone asks again for punches it missed: {"Resend":{"From":N}}.
    // It knows what it received; we only know what we sent (#6 level 3).
    if (jsonDoc.containsKey("Resend")) {
      int from = jsonDoc["Resend"]["From"] | 1;
      if (from < 1) from = 1;
      resendFrom = from;
      resendNext = from;
      resendTo = min(fsrHandler->getPunchCount(), MAX_PUNCH_LOG);
      lastResendMs = 0;
      Serial.printf("Resend requested: #%d to #%d\n", resendNext, resendTo);
      bluetoothHandler->clearMessage();
    }

    // Handle round commands
    if (jsonDoc.containsKey("RoundStatusCommand")) {
      int commandValue = jsonDoc["RoundStatusCommand"]["Command"];
      unsigned long elapsedSeconds = timeHandler->getElapsedSeconds();

      switch (commandValue) {
        case 1:  // Start round
          Serial.println("Starting the round at " + String(elapsedSeconds) + "s...");
          fsrHandler->resetPunchCount();
          clearPunchLog();
          timeHandler->reset();
          timeHandler->start();
          roundActive = true;
          isPaused = false;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Started\",\"Time\":\"" + String(elapsedSeconds) + "...s\"}");
          bluetoothHandler->clearMessage();
          break;
        case 2:  // Pause round
          Serial.println("Pausing the round at " + String(elapsedSeconds) + "s...");
          timeHandler->pause();
          isPaused = true;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Paused\",\"Time\":\"" + String(elapsedSeconds) + "...s\"}");
          bluetoothHandler->clearMessage();
          break;
        case 3:  // Resume round
          Serial.println("Resuming the round at " + String(elapsedSeconds) + "s...");
          timeHandler->resume();
          isPaused = false;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Resumed\",\"Time\":\"" + String(elapsedSeconds) + "...s\"}");
          bluetoothHandler->clearMessage();
          break;
        case 4:  // Reset round
          Serial.println("Resetting the round at " + String(elapsedSeconds) + "s...");
          fsrHandler->resetPunchCount();
          clearPunchLog();
          timeHandler->reset();
          timeHandler->start();
          roundActive = true;
          isPaused = false;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Reset\",\"Time\":\"0s\"}");
          bluetoothHandler->clearMessage();
          break;
        case 5:  // End round
          Serial.println("Ending the round at " + String(elapsedSeconds) + "s...");
          roundActive = false;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Ended\",\"FinalTime\":\"" + String(elapsedSeconds) + "s\"}");
          timeHandler->reset();
          fsrHandler->resetPunchCount();
          clearPunchLog();
          bluetoothHandler->clearMessage();
          break;
        default:
          Serial.println("Unknown Command Received.");
          bluetoothHandler->sendMessage("{\"Error\":\"Unknown Command\"}");
          bluetoothHandler->clearMessage();
          break;
      }
    }
  }
}

// Sends one stored punch every 20 ms (no burst that the BLE stack could drop,
// and the loop keeps detecting new punches meanwhile), only while the phone
// listens. Ends with {"Resend":"Done","From":a,"To":b}.
void BoxingApp::handleResend() {
  if (resendNext == 0 || !bluetoothHandler->isSubscribed()) return;
  unsigned long now = millis();
  if (now - lastResendMs < 20) return;
  lastResendMs = now;

  if (resendNext <= resendTo) {
    const PunchRecord& record = punchLog[resendNext - 1];
    // " | Resend" marks it: the phone accepts it only while it waits for one.
    bluetoothHandler->sendMessage(
      fsrHandler->formatPunch(resendNext, record.millivolts, record.elapsedMs) + " | Resend");
    resendNext++;
    return;
  }
  bluetoothHandler->sendMessage("{\"Resend\":\"Done\",\"From\":" + String(resendFrom)
                                + ",\"To\":" + String(resendTo) + "}");
  resendNext = 0;
}

void BoxingApp::clearPunchLog() {
  resendNext = 0;  // the stored punches belong to the round that just changed
}

void BoxingApp::sendPunchData() {
  unsigned long elapsedMilliseconds = timeHandler->getElapsedMilliseconds();

  if (fsrHandler->getFsrValue() > fsrHandler->getThreshold()) {
    fsrHandler->increasePunch();
    int number = fsrHandler->getPunchCount();
    if (number <= MAX_PUNCH_LOG) {
      punchLog[number - 1] = { elapsedMilliseconds, fsrHandler->getFsrValue() };
    }
    String punchDetails = fsrHandler->getPunchDetails(elapsedMilliseconds);
    //Serial.println(punchDetails); // print the message in terminal <--------------------------------------------
    bluetoothHandler->sendMessage(punchDetails);
  }
}