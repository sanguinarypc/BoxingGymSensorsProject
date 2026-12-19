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
    lastResendMs(0),
    roundId(0),
    logStart(1)
{
  bluetoothHandler = new BluetoothHandler();
  // fsrHandler = new FSRPunchDetector(6, fsrSensitivity);
  // PCB v2.0: 8 FSR through the CD74HC4067 mux.
  // SIG = IO4, S0 = IO22, S1 = IO21, S2 = IO7, FSR0..FSR7 on C0..C7
  fsrHandler = new FSRPunchDetector(4, { 22, 21, 7 }, 8,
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
      sendOpenPunch();  // a punch still open at the bell counts (#24)
      Serial.println("Round complete.");
      roundActive = false;
      bluetoothHandler->sendMessage("{\"RoundState\":\"Completed\"}");
      timeHandler->reset();
    }
  }
}

void BoxingApp::handleCommands() {
  // One command per loop; the others wait in the queue (BluetoothHandler).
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
    }

    // The phone asks again for punches it missed: {"Resend":{"From":N}}.
    // It knows what it received; we only know what we sent (#6 level 3).
    if (jsonDoc.containsKey("Resend")) {
      int from = jsonDoc["Resend"]["From"] | 1;
      if (from < 1) from = 1;
      resendFrom = from;
      // A sensor that joined the round late holds punches from logStart on;
      // "Done" still reports from the asked number, so the phone knows the
      // ones before were lost (#19).
      resendNext = max(from, logStart);
      resendTo = min(fsrHandler->getPunchCount(), MAX_PUNCH_LOG);
      lastResendMs = 0;
      Serial.printf("Resend requested: #%d to #%d\n", resendNext, resendTo);
    }

    // Handle round commands
    if (jsonDoc.containsKey("RoundStatusCommand")) {
      JsonObject cmd = jsonDoc["RoundStatusCommand"];
      int commandValue = cmd["Command"];
      uint32_t id = cmd["Id"] | 0UL;  // the phone's round id (#19); 0 from older apps
      unsigned long elapsedSeconds = timeHandler->getElapsedSeconds();

      switch (commandValue) {
        case 1:  // Start round
          // With "ElapsedMs" the phone brings a sensor that missed the round
          // start (off, out of range or restarted) into the running round.
          if (!cmd["ElapsedMs"].isNull()) {
            joinRound(id, cmd["ElapsedMs"] | 0UL, cmd["Paused"] | false, cmd["NextPunch"] | 1);
            break;
          }
          Serial.println("Starting the round at " + String(elapsedSeconds) + "s...");
          startRound(id, 1, 0);
          bluetoothHandler->sendMessage("{\"RoundState\":\"Started\",\"Time\":\"" + String(elapsedSeconds) + "...s\"}");
          break;
        case 2:  // Pause round
          Serial.println("Pausing the round at " + String(elapsedSeconds) + "s...");
          sendOpenPunch();
          timeHandler->pause();
          isPaused = true;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Paused\",\"Time\":\"" + String(elapsedSeconds) + "...s\"}");
          break;
        case 3:  // Resume round
          Serial.println("Resuming the round at " + String(elapsedSeconds) + "s...");
          timeHandler->resume();
          isPaused = false;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Resumed\",\"Time\":\"" + String(elapsedSeconds) + "...s\"}");
          break;
        case 4:  // Reset round
          Serial.println("Resetting the round at " + String(elapsedSeconds) + "s...");
          startRound(id, 1, 0);
          bluetoothHandler->sendMessage("{\"RoundState\":\"Reset\",\"Time\":\"0s\"}");
          break;
        case 5:  // End round
          Serial.println("Ending the round at " + String(elapsedSeconds) + "s...");
          sendOpenPunch();
          roundActive = false;
          bluetoothHandler->sendMessage("{\"RoundState\":\"Ended\",\"FinalTime\":\"" + String(elapsedSeconds) + "s\"}");
          timeHandler->reset();
          fsrHandler->resetPunchCount();
          clearPunchLog();
          roundId = 0;
          logStart = 1;
          break;
        default:
          Serial.println("Unknown Command Received.");
          bluetoothHandler->sendMessage("{\"Error\":\"Unknown Command\"}");
          break;
      }
    }
  }
}

// Starts this sensor's round: punch numbers from nextPunch, clock at elapsedMs.
void BoxingApp::startRound(uint32_t id, int nextPunch, unsigned long elapsedMs) {
  fsrHandler->cancelPendingPunch();  // an open punch belongs to no round now
  fsrHandler->setPunchCount(nextPunch - 1);
  clearPunchLog();
  logStart = nextPunch;
  roundId = id;
  timeHandler->reset();
  timeHandler->setElapsed(elapsedMs);
  timeHandler->start();
  roundActive = true;
  isPaused = false;
}

// #19: the phone sends a round start with "ElapsedMs" when a sensor comes back
// during a round. The same round id means this sensor is already in it (only
// the link dropped): keep its punches, align clock and pause with the phone.
// Otherwise it missed the start: join late, at the phone's time, numbering on
// after the punches the phone already has, so no number is used twice.
void BoxingApp::joinRound(uint32_t id, unsigned long elapsedMs, bool paused, int nextPunch) {
  if (elapsedMs >= (unsigned long)roundTime) {
    Serial.println("Join ignored: the round is already over.");
    return;
  }
  bool sameRound = (id != 0 && id == roundId);
  if (!sameRound) {
    startRound(id, max(nextPunch, 1), elapsedMs);
  } else if (!roundActive) {
    // Its own clock ended the round early (it missed a pause): go on.
    timeHandler->reset();
    timeHandler->setElapsed(elapsedMs);
    timeHandler->start();
    roundActive = true;
    isPaused = false;
  } else {
    timeHandler->setElapsed(elapsedMs);
  }
  if (paused && !isPaused) {
    sendOpenPunch();
    timeHandler->pause();
    isPaused = true;
  } else if (!paused && isPaused) {
    timeHandler->resume();
    isPaused = false;
  }
  Serial.printf("%s round %lu at %lus, next punch #%d%s\n", sameRound ? "Still in" : "Joined",
                (unsigned long)id, elapsedMs / 1000, fsrHandler->getPunchCount() + 1,
                isPaused ? " (paused)" : "");
  bluetoothHandler->sendMessage(String("{\"RoundState\":\"") + (sameRound ? "Running" : "Joined")
                                + "\",\"Time\":\"" + String(elapsedMs / 1000) + "s\",\"NextPunch\":"
                                + String(fsrHandler->getPunchCount() + 1) + "}");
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

// Pause, End or the bell while a punch waits for its peak: send it now, with
// the highest reading so far, before the clock stops (#24).
void BoxingApp::sendOpenPunch() {
  if (fsrHandler->takePendingPunch()) {
    sendPunchData();
  }
}

void BoxingApp::sendPunchData() {
  // #24: the punch is sent at its peak, up to 40 ms after it started; its
  // time is still the start (the clock never pauses while a punch is open).
  unsigned long elapsedMilliseconds = timeHandler->getElapsedMilliseconds();
  unsigned long sinceStart = fsrHandler->msSincePunchStart();
  elapsedMilliseconds = (elapsedMilliseconds > sinceStart) ? elapsedMilliseconds - sinceStart : 0;

  if (fsrHandler->getPeakValue() > fsrHandler->getThreshold()) {
    fsrHandler->increasePunch();
    int number = fsrHandler->getPunchCount();
    if (number <= MAX_PUNCH_LOG) {
      punchLog[number - 1] = { elapsedMilliseconds, fsrHandler->getPeakValue() };
    }
    String punchDetails = fsrHandler->getPunchDetails(elapsedMilliseconds);
    //Serial.println(punchDetails); // print the message in terminal <--------------------------------------------
    bluetoothHandler->sendMessage(punchDetails);
  }
}