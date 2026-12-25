// FSRPunchDetector.h
#ifndef FSR_PUNCH_DETECTOR_H
#define FSR_PUNCH_DETECTOR_H

#include <Arduino.h>
#include <vector>
#include <initializer_list>

class FSRPunchDetector {
private:
  // PCB v2.0: 8 FSR through a CD74HC4067 multiplexer (SparkFun BOB-09056).
  // The mux only connects one channel (C0..C7) to its SIG pin; the ESP32
  // chooses the channel with the select pins and reads SIG on one ADC pin.
  int sigPin;                   // SIG -> ADC input (IO4)
  std::vector<int> selectPins;  // S0, S1, S2 -> outputs (IO22, IO21, IO7)
  int numChannels;              // FSRs on C0..C(numChannels-1)
  static const unsigned int MUX_SETTLE_US = 5;  // after switching channel
  void selectChannel(int channel);
  int fsrSensitivity;
  int fsrThreshold;
  bool isPressed;
  int punchCount;
  int punchPower;
  float sensorVoltage;
  int fsrValue;
  unsigned long lastPunchTime;
  // #24 peak detection: a punch starts above the sensitivity and is reported
  // with its highest reading, when it drops below the threshold or after
  // PEAK_WINDOW_MS, whichever comes first. Its time stays the start.
  static const unsigned long PEAK_WINDOW_MS = 40;
  bool punchPending;
  int peakValue;

public:
  // SIG pin + select pins (S0 first) + number of FSR channels + sensitivity + threshold
  FSRPunchDetector(int sigPin,
                   const std::initializer_list<int>& selectPins,
                   int channels,
                   int sensitivity,
                   int threshold);

  void setup();
  bool checkPunch();  // true once a punch is complete (its peak is known)
  bool takePendingPunch();    // true if a punch was still open: it is now complete
  void cancelPendingPunch();  // a new round: an open punch belongs to no round
  unsigned long msSincePunchStart();
  int  getPeakValue();

  float getSensorVoltage();
  int   getFsrValue();

  void  setSensitivity(int value);
  int   getSensitivity();
  void  setThreshold(int value);
  int   getThreshold();

  void  increasePunch();
  int   getPunchCount();
  void  resetPunchCount();
  void  setPunchCount(int count);  // join a round: number on from the phone's (#19)
  String getPunchDetails(unsigned long elapsedMilliseconds);
  // Same text as getPunchDetails, for a stored punch (resend after reconnect).
  String formatPunch(int count, int millivolts, unsigned long elapsedMilliseconds);

  // Internals for result formatting
  void calculateResults(int fsrSensorValue,
                        float R_FSR,
                        unsigned long punchTimestamp,
                        String &outputMessage);
};

#endif  // FSR_PUNCH_DETECTOR_H
