// lib/services/match_keep_awake.dart
import 'dart:async';

import 'package:flutter/foundation.dart';

/// iPhone only: keeps a running match going while the app is in the
/// background (#33).
///
/// iOS suspends a background app about 10 seconds after the last message
/// from a Bluetooth device, and then the next round would start late. Punches
/// are such messages; a quiet spell (a break, a slow round) has none. So after
/// [quietSeconds] with nothing heard, one sensor is asked for the punches the
/// phone may have missed, and its answer is the message. (Reading the signal
/// strength is not enough: tried on 26/12/2026, the app was suspended.)
///
/// On Android nothing here ever starts.
class MatchKeepAwake {
  MatchKeepAwake({
    required this.needed,
    required this.connected,
    required this.ask,
  });

  /// True while the app is in the background and the match is not paused.
  final bool Function() needed;
  final Iterable<String> Function() connected;

  /// Sends the question; the answer comes to [heard].
  final Future<void> Function(String device) ask;

  /// Leaves time to ask again before iOS suspends the app.
  static const quietSeconds = 3;

  Timer? _timer;
  int _quiet = 0;
  final Set<String> _asked = {}; // in this quiet spell
  final Set<String> _sending = {}; // the question has not left yet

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
    _asked.clear();
  }

  void _tick() {
    _quiet++;
    if (_quiet < quietSeconds || !needed()) return;
    final free = connected().where((d) => !_sending.contains(d)).toList();
    if (free.isEmpty) return;
    // No answer within a second: the other sensor is asked, then again.
    if (free.every(_asked.contains)) _asked.clear();
    unawaited(_send(free.firstWhere((d) => !_asked.contains(d))));
  }

  Future<void> _send(String device) async {
    _asked.add(device);
    _sending.add(device);
    try {
      await ask(device);
    } catch (e) {
      debugPrint("Keep awake: could not ask $device: $e");
    } finally {
      _sending.remove(device);
    }
  }
}
