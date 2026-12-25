import 'dart:collection';

import 'package:flutter/foundation.dart';

/// Punches for the BoxerServer wait here and are handed to Bluetooth one at a
/// time, in order (#29). The Bluetooth queue sends in arrival order, so if
/// every punch went there at once, a Pause/Resume sent directly would wait
/// behind all of them (8–23 s at 9 punches/s). Now it waits behind at most one.
class BoxerServerPunchQueue {
  BoxerServerPunchQueue(this._send);

  final Future<void> Function(String message) _send;
  final Queue<String> _waiting = Queue<String>();
  bool _sending = false;

  /// Punches not yet handed to Bluetooth.
  int get length => _waiting.length;

  void add(String message) {
    _waiting.add(message);
    if (!_sending) _drain();
  }

  Future<void> _drain() async {
    _sending = true;
    while (_waiting.isNotEmpty) {
      final next = _waiting.removeFirst();
      try {
        await _send(next);
      } catch (e) {
        // One failed punch must not stop the ones behind it.
        debugPrint("❌ BoxerServer punch not sent: $e");
      }
    }
    _sending = false;
  }
}
