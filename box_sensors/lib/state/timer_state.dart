// lib/state/timer_state.dart
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/utils/device_config.dart';

enum MatchState { notStarted, running, breakTime, paused, ended }

class TimerState with ChangeNotifier {
  TimerState({int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// The phone's clock. The countdown is worked out from it, not counted
  /// tick by tick: iOS stops the ticks while the app is suspended, and a
  /// counter would fall behind by that much (#33).
  final int Function() _nowMs;
  int _phaseStart = 0; // when this round or break began
  int _lastTick = 0;

  int _countdown = 0;
  int _round = 1;
  int roundTime = 0;
  int breakTime = 0;
  int rounds = 0;
  int totalRounds = 0;

  Timer? _timer;
  MatchState _matchState = MatchState.notStarted;
  MatchState? _previousState;

  bool _isStartEnabled = true;
  bool _isPauseEnabled = false;
  bool _isResumeEnabled = false;
  bool _isEndEnabled = false;

  bool _isStartButtonDisabled = false;
  bool _isEndButtonDisabled = true;
  bool _isPauseButtonDisabled = true;
  bool _isResumeButtonDisabled = true;

  VoidCallback? _sendSettingsAndStartRoundCallback;
  final AudioPlayer _audioPlayer = AudioPlayer();

  // Database & Bluetooth dependencies, to be set via initialize().
  late DatabaseHelper _dbHelper;
  late BluetoothManager _bluetoothManager;
  int? _matchId;
  String? _eventId;
  String? get eventId => _eventId;

  bool _disposed = false; // Track if the notifier is disposed.

  // Dashboard reset, sent when Start is pressed (before the "Get Ready!" countdown).
  Future<void>? _serverReset;

  // ─── Your safe‐call helper ─────────────────────────────────────────────────
  void _safeCall(void Function() fn) {
    if (_disposed) return;
    try {
      fn();
    } catch (e, st) {
      debugPrint("TimerState caught: $e\n$st");
    }
  }

  // Same as _safeCall, for async work: also catches errors after an await.
  Future<void> _safeCallAsync(Future<void> Function() fn) async {
    if (_disposed) return;
    try {
      await fn();
    } catch (e, st) {
      debugPrint("TimerState caught: $e\n$st");
    }
  }

  // Getters for countdown and round.
  int get countdown => _countdown;
  int get round => _round;

  // Getters for match states.
  bool get isRunning => _matchState == MatchState.running;
  bool get isBreak => _matchState == MatchState.breakTime;
  bool get isPaused => _matchState == MatchState.paused;
  bool get isEndMatch => _matchState == MatchState.ended;

  /// In a break, running or paused: the countdown is the break's, and the
  /// round has already run in full.
  bool get isInBreak =>
      _matchState == MatchState.breakTime ||
      (_matchState == MatchState.paused &&
          _previousState == MatchState.breakTime);

  /// How the match ended; null until its result is saved.
  MatchResult? get result => _result;
  MatchResult? _result;

  int get _elapsedSeconds => isInBreak ? roundTime : roundTime - _countdown;

  /// Fight time so far ("mm:ss"): the full rounds before this one plus this
  /// round's part, breaks not counted.
  String get fightTime {
    final seconds = (_round - 1) * roundTime + _elapsedSeconds;
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
        '${(seconds % 60).toString().padLeft(2, '0')}';
  }

  // Getters and setters for button enabled flags.
  bool get isStartEnabled => _isStartEnabled;
  bool get isPauseEnabled => _isPauseEnabled;
  bool get isResumeEnabled => _isResumeEnabled;
  bool get isEndEnabled => _isEndEnabled;

  bool get isStartButtonDisabled => _isStartButtonDisabled;
  set isStartButtonDisabled(bool value) => _safeCall(() {
    _isStartButtonDisabled = value;
    notifyListeners();
  });

  bool get isEndButtonDisabled => _isEndButtonDisabled;
  set isEndButtonDisabled(bool value) => _safeCall(() {
    _isEndButtonDisabled = value;
    notifyListeners();
  });

  bool get isPauseButtonDisabled => _isPauseButtonDisabled;
  set isPauseButtonDisabled(bool value) => _safeCall(() {
    _isPauseButtonDisabled = value;
    notifyListeners();
  });

  bool get isResumeButtonDisabled => _isResumeButtonDisabled;
  set isResumeButtonDisabled(bool value) => _safeCall(() {
    _isResumeButtonDisabled = value;
    notifyListeners();
  });

  /// Initializes TimerState with the required dependencies.
  void initialize(
    DatabaseHelper dbHelper,
    BluetoothManager bluetoothManager,
    int matchId,
    String? eventId,
  ) => _safeCall(() {
    _dbHelper = dbHelper;
    _bluetoothManager = bluetoothManager;
    _matchId = matchId;
    _eventId = eventId;
    _result = null;
    notifyListeners();
  });

  /// Tells the dashboard a match is starting, as soon as Start is pressed,
  /// so it is ready before the "Get Ready!" countdown ends.
  void resetServerDataEarly() => _safeCall(() {
    _serverReset = _bluetoothManager.resetServerData();
  });

  /// Formats seconds into "mm:ss:00" format to match the punch data format (mm:ss:cs).
  /// We assume 00 centiseconds for these system events as they happen on the second tick.
  String _formatSystemTime(int totalSeconds) {
    int minutes = totalSeconds ~/ 60;
    int seconds = totalSeconds % 60;
    String minStr = minutes.toString().padLeft(2, '0');
    String secStr = seconds.toString().padLeft(2, '0');
    return "$minStr:$secStr:00";
  }

  /// Called once to kick off Round 1 and every subsequent round via the callback.
  void startCountdown(VoidCallback sendStartRoundCallback) =>
      _safeCallAsync(() async {
        _sendSettingsAndStartRoundCallback = sendStartRoundCallback;
        _matchState = MatchState.running;
        _round = 1;
        _countdown = roundTime;
        _isStartButtonDisabled = true;
        _bluetoothManager.setMatchInProgress(true);
        // Pause is enabled once the Start goes out, below (#25).
        _isPauseButtonDisabled = true;
        _isEndButtonDisabled = false;
        _isResumeButtonDisabled = true;
        notifyListeners();

        // The round is saved before its Start goes out: every punch then
        // finds its round (#25).
        await _insertRound();
        // Reset server data if this is the start of the match (Round 1).
        // It was already sent when Start was pressed; only wait for it to finish,
        // so RoundStart reaches the dashboard after the reset.
        if (_round == 1) {
          await (_serverReset ?? _bluetoothManager.resetServerData());
          _serverReset = null;
        }
        // End was pressed while waiting: no round to start.
        if (_matchState == MatchState.ended) return;
        _bluetoothManager.sendSystemEvent(
          _round,
          "RoundStart",
          timestamp: _formatSystemTime(0),
        );
        _sendSettingsAndStartRoundCallback?.call();
        _isPauseButtonDisabled = false;
        notifyListeners();

        _runClock();
      });

  /// Runs the clock of a round or a break that began at [startedAt] (now if
  /// left out).
  void _runClock({int? startedAt}) {
    _lastTick = _nowMs();
    _phaseStart = startedAt ?? _lastTick;
    _scheduleTick();
  }

  int get _phaseLength =>
      _matchState == MatchState.breakTime ? breakTime : roundTime;

  /// The next tick comes when the phase is a whole second older, so small
  /// delays do not add up.
  void _scheduleTick() {
    _timer?.cancel();
    final elapsed = _lastTick - _phaseStart;
    final next = ((elapsed / 1000).round() + 1) * 1000;
    _timer = Timer(
      Duration(milliseconds: next - elapsed),
      () => _safeCall(_tick),
    );
  }

  void _tick() {
    final now = _nowMs();
    // The phone's clock was set back: this tick counts as one second.
    if (now < _lastTick) _phaseStart += now - _lastTick - 1000;
    _lastTick = now;
    final left = _phaseLength - ((now - _phaseStart) / 1000).round();
    if (left >= 0) {
      _countdown = left;
      if (_countdown <= 10) _playSound();
      _scheduleTick();
    } else if (_matchState == MatchState.breakTime) {
      _round++;
      _startRound();
    } else if (_round < rounds) {
      // The break began when the round ended, even if the app slept then.
      _startBreak(_phaseStart + (roundTime + 1) * 1000);
    } else {
      _safeCallAsync(_endMatch);
    }
    notifyListeners();
  }

  void _startRound() => _safeCallAsync(() async {
    _countdown = roundTime;
    _matchState = MatchState.running;
    // The break's timer stops now, not after the wait below: else it ticks
    // on and could start another round. No pause until the Start goes out:
    // the round has not begun yet (#25).
    _timer?.cancel();
    _isPauseButtonDisabled = true;
    notifyListeners();

    // The round is saved before its Start goes out (#25).
    await _insertRound();
    // End was pressed while waiting: no round to start.
    if (_matchState == MatchState.ended) return;
    _sendSettingsAndStartRoundCallback?.call();
    _isPauseButtonDisabled = false;
    notifyListeners();
    _bluetoothManager.sendSystemEvent(
      _round,
      "RoundStart",
      timestamp: _formatSystemTime(0),
    );

    _runClock();
  });

  // Starts a break period between rounds.
  void _startBreak(int startedAt) => _safeCall(() {
    final passed = ((_nowMs() - startedAt) / 1000).round();
    _countdown = (breakTime - passed).clamp(0, breakTime);
    _matchState = MatchState.breakTime;
    _matchState = MatchState.breakTime;
    _bluetoothManager.sendSystemEvent(
      _round,
      "RoundEnd",
      timestamp: _formatSystemTime(roundTime),  // timestamp: _formatSystemTime(0),
    );
    _runClock(startedAt: startedAt);
  });

  /// Ends the match.
  void endMatch() => _safeCallAsync(_endMatch);

  /// Manually ends the match, with the result the user chose.
  void endMatchManually([MatchResult? chosen]) =>
      _safeCallAsync(() => _endMatch(chosen));

  Future<void> _endMatch([MatchResult? chosen]) async {
    // Already ended: a late "Completed" from a sensor must not write a winner
    // by punches over the one the user chose.
    if (_matchState == MatchState.ended) return;
    _timer?.cancel();
    // Only a game that was really running has a finish to save.
    final bool wasPlaying = _matchState != MatchState.notStarted;

    // If ending manually, countdown has value. If ended naturally, countdown is 0.
    final int elapsedSeconds = _elapsedSeconds;
    final String finishTime = fightTime;
    // The round the match stopped in (in a break: the round just finished).
    final int endedRound = _round;

    _matchState = MatchState.ended;
    _countdown = 0;
    _round = 1;
    resetButtonStates();

    _bluetoothManager.sendSystemEvent(
      endedRound,
      "MatchEnd",
      timestamp: _formatSystemTime(elapsedSeconds), // timestamp: _formatSystemTime(0),
      result: chosen,
    );

    if (_eventId != null && wasPlaying) {
      try {
        await _dbHelper.updateEventFinish(_eventId!, endedRound, finishTime);
      } catch (e) {
        debugPrint("Error saving game finish: $e");
      }
    }

    if (_eventId != null) {
      try {
        var result = chosen;
        final method = chosen?.method ?? WinMethod.punchCount;
        if (result == null || method.byCount) {
          final counts = await _dbHelper.getEventPunchCounts(_eventId!);
          result = MatchResult.fromCounts(
            counts[DeviceConfig.blueBoxer] ?? 0,
            counts[DeviceConfig.redBoxer] ?? 0,
            method,
          );
        }
        await _dbHelper.updateEventResult(_eventId!, result);
        _result = result;
      } catch (e) {
        debugPrint("Error updating event winner: $e");
      }
    }

    notifyListeners();
  }

  /// Pauses the timer. With [redraw] false the screen is left to [redrawAfter].
  void pauseTimer({bool redraw = true}) => _safeCall(() {
    if (_matchState == MatchState.running ||
        _matchState == MatchState.breakTime) {
      _timer?.cancel();
      _previousState = _matchState;
      _matchState = MatchState.paused;
      _isPauseButtonDisabled = true;
      _isResumeButtonDisabled = false;
      if (redraw) notifyListeners();
    }
  });

  /// Redraws the screen once [sent] is done, or after [limit] at the latest.
  /// Rebuilding the match screen keeps Dart busy, and the Bluetooth plugin
  /// hands commands to Android one at a time: a rebuild right after Pause held
  /// back the second sensor's command by up to ~300 ms (#26).
  Future<void> redrawAfter(
    Future<void> sent, {
    Duration limit = const Duration(milliseconds: 500),
  }) async {
    try {
      await sent.timeout(limit, onTimeout: () {});
    } finally {
      _safeCall(notifyListeners);
    }
  }

  /// Resumes the timer if paused.
  void resumeTimer() => _safeCall(() {
    if (_matchState == MatchState.paused) {
      _matchState = _previousState ?? _matchState;
      _isPauseButtonDisabled = false;
      _isResumeButtonDisabled = true;

      // On from the second it was paused at.
      final elapsed = _phaseLength - _countdown;
      _runClock(startedAt: _nowMs() - elapsed * 1000);
    }
  });

  /// Resets button flags to their initial values.
  void resetButtonStates() => _safeCall(() {
    _isStartEnabled = true;
    _isPauseEnabled = false;
    _isResumeEnabled = false;
    _isEndEnabled = false;
    _isStartButtonDisabled = false;
    _bluetoothManager.setMatchInProgress(false);
    _isPauseButtonDisabled = true;
    _isResumeButtonDisabled = true;
    _isEndButtonDisabled = true;
    notifyListeners();
  });

  /// Plays a sound when the countdown is low.
  void _playSound() async {
    try {
      await _audioPlayer.setVolume(1.0);
      await _audioPlayer.play(AssetSource('sounds/timetick.mp3'));
    } catch (e) {
      debugPrint("Error playing sound: $e");
    }
  }

  /// Inserts a new round into the database and updates BluetoothManager.
  Future<void> _insertRound() async {
    if (_matchId != null) {
      try {
        final roundId = await _dbHelper.insertRound(
          matchId: _matchId!,
          round: _round,
          eventId: _eventId,
        );
        _bluetoothManager.setCurrentRoundId(roundId);
        _bluetoothManager.setCurrentRoundNumber(_round);
        _bluetoothManager.setCurrentMatchId(_matchId);
      } catch (e) {
        debugPrint("Error inserting round: $e");
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _audioPlayer.dispose();
    _disposed = true;
    super.dispose();
  }
}
