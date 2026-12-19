#ifndef BOXING_APP_H
#define BOXING_APP_H

#include <Arduino.h>
#include "BluetoothHandler.h"
#include "FSRPunchDetector.h"
#include "TimeHandler.h"
// #include "SleepHandler.h"

class BoxingApp {
private:
  BluetoothHandler* bluetoothHandler;
  FSRPunchDetector* fsrHandler;
  TimeHandler* timeHandler;

  // App configuration
  bool startReading;
  long roundTime;
  long breakTime;
  int fsrSensitivity;
  int fsrThreshold;
  bool isPaused;
  unsigned long elapsedTime;
  int command;
  bool roundActive;

  // added for debugging messages
  String lastSentPunch;     // Stores the last punch details to detect duplicates
  int duplicatePunchCount;  // Counts how many times the same punch was detected

  // Punch log of the current round (#6 level 3): every punch is kept, so the
  // phone can ask again for the ones it missed while disconnected.
  struct PunchRecord {
    unsigned long elapsedMs;
    int millivolts;
  };
  static const int MAX_PUNCH_LOG = 2048;  // punch N is punchLog[N - 1]
  PunchRecord punchLog[MAX_PUNCH_LOG];
  int resendFrom;  // first punch number the phone asked for
  int resendNext;  // next punch number to resend (0 = no resend running)
  int resendTo;    // last punch number of the running resend
  unsigned long lastResendMs;

  // #19: the phone's id of the round this sensor is in (0 = none), and the
  // first punch number this sensor holds in it (1, or later if it joined late).
  uint32_t roundId;
  int logStart;

  void handleCommands();
  void handleResend();
  void clearPunchLog();
  void startRound(uint32_t id, int nextPunch, unsigned long elapsedMs);
  void joinRound(uint32_t id, unsigned long elapsedMs, bool paused, int nextPunch);

public:
  BoxingApp();
  void setup();
  void loop();
  void sendPunchData();  // Sends punch data with duplicate prevention
  void sendOpenPunch();  // Sends a punch still waiting for its peak (#24)
};

#endif  // BOXING_APP_H