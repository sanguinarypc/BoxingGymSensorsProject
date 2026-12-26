// lib/services/match_keep_awake.dart
import 'dart:async';

import 'package:flutter/foundation.dart';

/// iPhone only: keeps the match clock running while the app is in the
/// background (#33).
///
/// iOS suspends a background app about 10 seconds after its last Bluetooth
/// event, and the clock stops with it. Punches are such events; only a quiet
/// spell (a break, a slow round) needs help. So after [quietSeconds] with
/// nothing heard, one connected device's signal strength is read: the phone
/// answers from its own Bluetooth chip, nothing is sent to the sensor.
///
/// On Android nothing here ever starts.
class MatchKeepAwake {
  MatchKeepAwake({
    required this.needed,
    required this.connected,
    required this.readSignal,
  });

  /// True while the app is in the background and the match clock is running.
  final bool Function() needed;

  /// The connected devices, the one to ask first in front.
  final Iterable<String> Function() connected;
  final Future<void> Function(String device) readSignal;

  /// Leaves time for two more tries before iOS suspends the app.
  static const quietSeconds = 3;

  Timer? _timer;
  int _quiet = 0;
  final Set<String> _waiting = {}; // asked, no answer yet
  final Set<String> _failed = {}; // did not answer in this quiet spell

  void start() {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    stop();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    heard();
  }

  /// A device sent something: the app stays awake by itself.
  void heard() {
    _quiet = 0;
    _failed.clear();
  }

  void _tick() {
    _quiet++;
    if (_quiet < quietSeconds || !needed()) return;
    final free = connected().where((d) => !_waiting.contains(d)).toList();
    if (free.isEmpty) return;
    if (free.every(_failed.contains)) _failed.clear();
    unawaited(_ask(free.firstWhere((d) => !_failed.contains(d))));
  }

  Future<void> _ask(String device) async {
    _waiting.add(device);
    try {
      await readSignal(device);
      heard();
    } catch (e) {
      debugPrint("Keep awake: no signal reading from $device: $e");
      _failed.add(device); // the next second another device is asked
    } finally {
      _waiting.remove(device);
    }
  }
}
