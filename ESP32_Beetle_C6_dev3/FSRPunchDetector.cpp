// FSRPunchDetector.cpp
#include "FSRPunchDetector.h"
#include <Arduino.h>

// Declare that DEVICE_NAME is defined in another file (boxingApp.cpp)
extern String DEVICE_NAME;

FSRPunchDetector::FSRPunchDetector(int sig,
                                   const std::initializer_list<int>& selects,
                                   int channels,
                                   int sensitivity,
                                   int threshold)
  : sigPin(sig),
    selectPins(selects.begin(), selects.end()),
    numChannels(channels),
    fsrSensitivity(sensitivity),
    fsrThreshold(threshold),
    isPressed(false),
    punchCount(0),
    punchPower(0),
    sensorVoltage(0.0f),
    fsrValue(0),
    lastPunchTime(0UL),
    punchPending(false),
    peakValue(0) {}

void FSRPunchDetector::setup() {
  pinMode(sigPin, INPUT);
  for (auto pin : selectPins) {
    pinMode(pin, OUTPUT);
    digitalWrite(pin, LOW);  // channel 0
  }
  Serial.println("FSR Punch Detector Initialized (mux, " + String(numChannels) + " FSR).");
}

// Bit i of the channel number goes to select pin i (S0 = bit 0).
void FSRPunchDetector::selectChannel(int channel) {
  for (size_t i = 0; i < selectPins.size(); i++) {
    digitalWrite(selectPins[i], (channel >> i) & 1 ? HIGH : LOW);
  }
  delayMicroseconds(MUX_SETTLE_US);
}

bool FSRPunchDetector::checkPunch() {
  const unsigned long debounceDelay = 200;  // ms between punches
  unsigned long now = millis();

  // Read all sensors and track the maximum reading
  int maxReading = 0;
  for (int ch = 0; ch < numChannels; ch++) {
    selectChannel(ch);
    analogReadMilliVolts(sigPin);  // discarded: lets the ADC settle on the new channel
    int mv = analogReadMilliVolts(sigPin);
    if (mv > maxReading) {
      maxReading = mv;
    }
  }
  fsrValue = maxReading;

  // If we detect a new hit above sensitivity: the punch starts here (#24)
  if (maxReading > fsrSensitivity && !isPressed) {
    if (now - lastPunchTime > debounceDelay) {
      isPressed = true;
      lastPunchTime = now;
      punchPending = true;
      peakValue = maxReading;
    }
    return false;
  }
  if (punchPending && maxReading > peakValue) {
    peakValue = maxReading;
  }
  // Reset when reading drops below threshold
  bool released = (maxReading < fsrThreshold && isPressed);
  if (released) {
    isPressed = false;
  }
  // Report it with its peak once released, or at the end of the window
  if (punchPending && (released || now - lastPunchTime >= PEAK_WINDOW_MS)) {
    punchPending = false;
    return true;
  }

  return false;
}

bool FSRPunchDetector::takePendingPunch() {
  if (!punchPending) return false;
  punchPending = false;
  return true;
}

void FSRPunchDetector::cancelPendingPunch() {
  punchPending = false;
}

unsigned long FSRPunchDetector::msSincePunchStart() {
  return millis() - lastPunchTime;
}

int FSRPunchDetector::getPeakValue() {
  return peakValue;
}

String FSRPunchDetector::getPunchDetails(unsigned long elapsedMilliseconds) {
  String details = "";

  sensorVoltage = peakValue / 1000.0;
  float R_FSR = 0.0;  // Optional: calculate resistance if needed

  calculateResults(peakValue, R_FSR, elapsedMilliseconds, details);
  details = "Punch Count: " + String(punchCount) + " " + details;
  return details;
}

String FSRPunchDetector::formatPunch(int count, int millivolts, unsigned long elapsedMilliseconds) {
  String details = "";
  calculateResults(millivolts, 0.0, elapsedMilliseconds, details);
  return "Punch Count: " + String(count) + " " + details;
}

void FSRPunchDetector::calculateResults(int fsrSensorValue,
                                        float R_FSR,
                                        unsigned long punchTimestamp,
                                        String& outputMessage) {
  unsigned long minutes = punchTimestamp / 60000;
  unsigned long seconds = (punchTimestamp % 60000) / 1000;
  unsigned long hundredths = (punchTimestamp % 1000) / 10;

  char timestampFormatted[12];
  sprintf(timestampFormatted, "%02lu:%02lu:%02lu", minutes, seconds, hundredths);

  outputMessage += "Timestamp: " + String(timestampFormatted)
                   + " Device: " + DEVICE_NAME
                   + " | Sensor millivolts: " + String(fsrSensorValue);
}

float FSRPunchDetector::getSensorVoltage() {
  return sensorVoltage;
}

void FSRPunchDetector::setSensitivity(int value) {
  fsrSensitivity = value;
}

void FSRPunchDetector::setThreshold(int value) {
  fsrThreshold = value;
}

int FSRPunchDetector::getFsrValue() {
  return fsrValue;
}

int FSRPunchDetector::getSensitivity() {
  return fsrSensitivity;
}

int FSRPunchDetector::getThreshold() {
  return fsrThreshold;
}

void FSRPunchDetector::increasePunch() {
  punchCount++;
}

int FSRPunchDetector::getPunchCount() {
  return punchCount;
}

void FSRPunchDetector::resetPunchCount() {
  punchCount = 0;
}

void FSRPunchDetector::setPunchCount(int count) {
  punchCount = count;
}
