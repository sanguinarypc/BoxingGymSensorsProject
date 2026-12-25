// lib/services/rssi_signal_level.dart
//
// The Connect screen's signal word (#17): Strong, Good or Weak.
//
// Measured 19/12/2026 on the Honor: indoors, the signal of a sensor moved from
// 1 m to about 3 m fell only 3-3.5 dBm, while BlueBoxer read 13-15 dBm below
// RedBoxer at the same place and jumped by up to 37 dBm between two readings.
// So RSSI cannot tell 1 m from 3 m here, and the old distance in meters
// (BluetoothManager.calculateDistance) is kept, switched off, not deleted.
import 'dart:collection';

/// How strong a device's signal is, strongest first.
enum SignalLevel { strong, good, weak }

/// Smooths each device's RSSI readings and turns them into a [SignalLevel].
///
/// 1. The value shown is the median of the last [window] readings, so one
///    stray reading (BlueBoxer: -82 among -50s) moves nothing.
/// 2. A level changes only when that value is [margin] dBm past the border,
///    so a value going up and down around -65 does not flicker.
/// 3. Readings more than [maxGap] apart start over: after a while on another
///    tab, old readings say nothing about now.
class RssiSignalLevels {
  RssiSignalLevels({
    this.window = 5,
    this.margin = 3,
    this.maxGap = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// The Connect screen shows the old distance in meters when true. Settings
  /// can change it; this is what it starts as (and what it falls back to).
  static const bool showDistanceInMetersByDefault = false;

  /// Lowest RSSI (dBm) for each level; below [goodFrom] is weak.
  static const int strongFrom = -65;
  static const int goodFrom = -80;

  /// 5 readings, about 10 s with the Connect screen's reading every 2 s.
  final int window;
  final int margin;
  final Duration maxGap;
  final DateTime Function() _now;

  final Map<String, Queue<int>> _readings = {};
  final Map<String, DateTime> _lastAt = {};
  final Map<String, SignalLevel> _levels = {};

  /// Adds one reading. Android gives 127 when there is none: values from 0 up
  /// are not readings and are left out.
  void add(String device, int rssi) {
    if (rssi >= 0) return;
    final now = _now();
    final last = _lastAt[device];
    if (last != null && now.difference(last) > maxGap) {
      _readings.remove(device);
      _levels.remove(device);
    }
    _lastAt[device] = now;
    final readings = _readings.putIfAbsent(device, Queue<int>.new)..add(rssi);
    if (readings.length > window) readings.removeFirst();
    final value = _median(readings);
    final current = _levels[device];
    _levels[device] = current == null ? levelOf(value) : _next(current, value);
  }

  /// The smoothed RSSI, or null before the first reading.
  int? value(String device) {
    final readings = _readings[device];
    return readings == null ? null : _median(readings);
  }

  /// The level, or null before the first reading.
  SignalLevel? level(String device) => _levels[device];

  /// Forgets every device, as a new scan forgets the old RSSI values.
  void clear() {
    _readings.clear();
    _lastAt.clear();
    _levels.clear();
  }

  /// The level of [rssi] with no margin.
  static SignalLevel levelOf(int rssi) => rssi >= strongFrom
      ? SignalLevel.strong
      : rssi >= goodFrom
      ? SignalLevel.good
      : SignalLevel.weak;

  // Moves to a stronger (weaker) level only when the value, [margin] weaker
  // (stronger) than it is, still belongs there.
  SignalLevel _next(SignalLevel current, int value) {
    final plain = levelOf(value);
    if (plain.index < current.index) {
      final sure = levelOf(value - margin);
      return sure.index < current.index ? sure : current;
    }
    if (plain.index > current.index) {
      final sure = levelOf(value + margin);
      return sure.index > current.index ? sure : current;
    }
    return current;
  }

  static int _median(Iterable<int> readings) {
    final sorted = readings.toList()..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid]
        : ((sorted[mid - 1] + sorted[mid]) / 2).round();
  }
}
