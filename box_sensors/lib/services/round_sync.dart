import 'dart:convert';

/// What the phone knows about the running round, kept from the commands it
/// sends to all devices, so a sensor that missed the round start (it was off,
/// out of range or restarted) can join the round when it comes back (#19).
///
/// The phone is the source of truth: a sensor that reconnects gets the whole
/// state again (settings, round id, time, pause), not the events it missed.
class RoundSync {
  RoundSync({int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final int Function() _nowMs;

  String? _settings; // the last SensorSettings message, as sent
  int _roundTimeMs = 0;
  int? _roundId; // null: no round running
  int _startedAt = 0;
  int _pausedTotalMs = 0;
  int? _pausedAt;

  /// Watches a message sent to all devices and returns the one to send: a
  /// round start or reset gets a new round "Id", so a sensor can tell
  /// whether it is already in the round it is asked to join.
  String onSend(String message) {
    final Object? parsed;
    try {
      parsed = jsonDecode(message);
    } on FormatException {
      return message;
    }
    if (parsed is! Map<String, dynamic>) return message;

    final settings = parsed['SensorSettings'];
    if (settings is Map) {
      _settings = message;
      _roundTimeMs = int.tryParse('${settings['RoundTime']}') ?? 0;
    }

    final status = parsed['RoundStatusCommand'];
    if (status is! Map<String, dynamic>) return message;
    final now = _nowMs();
    switch (status['Command']) {
      case 1 || 4: // start, reset: a new round
        var id = now % 2000000000 + 1; // fits the sensor's 32 bits
        if (id == _roundId) id++;
        _roundId = id;
        _startedAt = now;
        _pausedTotalMs = 0;
        _pausedAt = null;
        return jsonEncode({
          ...parsed,
          'RoundStatusCommand': {...status, 'Id': id},
        });
      case 2: // pause
        if (_roundId != null) _pausedAt ??= now;
      case 3: // resume
        final pausedAt = _pausedAt;
        if (pausedAt != null) {
          _pausedTotalMs += now - pausedAt;
          _pausedAt = null;
        }
      case 5: // end
        clear();
    }
    return message;
  }

  /// The match is paused, in a round or in its break.
  bool get isPaused => _pausedAt != null;

  /// A round runs that a sensor can still join: started, not ended, not in
  /// the break, more than a second left (paused counts as running).
  bool get canJoin => _elapsedToJoin() != null;

  /// The settings to send first to a sensor that joins the running round (a
  /// restarted sensor lost them). Null when there is nothing to join.
  String? joinSettings() => _elapsedToJoin() == null ? null : _settings;

  /// The round start that brings a sensor into the running round: the
  /// round's id, its time, its pause and the sensor's next punch number.
  /// Call it right before sending it, after the settings: the sensor sets
  /// its clock to this time when it gets it, so it must not be built before
  /// other writes (#19). Null when no round runs: none started, ended, in
  /// the break (the next round start reaches the sensor then).
  String? joinCommand({required int nextPunch}) {
    final elapsed = _elapsedToJoin();
    if (elapsed == null) return null;
    return jsonEncode({
      'RoundStatusCommand': {
        'Command': 1,
        'Id': _roundId,
        'ElapsedMs': elapsed,
        'Paused': _pausedAt != null,
        'NextPunch': nextPunch,
      },
    });
  }

  /// A pause (2) or resume (3) for a sensor, sent as the round's state: the
  /// phone's round time and whether it is paused. The sensor sets its clock
  /// to it, so the delay of each command does not add up over many pauses
  /// (#20). Call it after [onSend] of that command. Null for any other
  /// message, or when no round can be joined: the plain command goes then.
  String? stateCommand(String sent, {required int nextPunch}) {
    if (!RegExp(r'"Command":[23]\b').hasMatch(sent)) return null;
    return joinCommand(nextPunch: nextPunch);
  }

  /// The round's time now, null when there is no round to join.
  int? _elapsedToJoin() {
    if (_roundId == null) return null;
    final now = _nowMs();
    final pausedAt = _pausedAt;
    final elapsed =
        now - _startedAt - _pausedTotalMs - (pausedAt == null ? 0 : now - pausedAt);
    // Less than a second left: not worth starting the sensor.
    if (_roundTimeMs > 0 && elapsed >= _roundTimeMs - 1000) return null;
    return elapsed;
  }

  /// The match ended: there is no round to join.
  void clear() {
    _roundId = null;
    _pausedAt = null;
  }
}
