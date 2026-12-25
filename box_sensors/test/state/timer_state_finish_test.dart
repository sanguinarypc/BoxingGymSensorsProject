// Checks how a game's finish (round + fight time) is saved when it ends,
// and that a late "Completed" from a sensor does not overwrite it.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/state/timer_state.dart';

/// Records every finish the timer saves; no real database.
class FakeDb implements DatabaseHelper {
  FakeDb([List<String>? events]) : events = events ?? [];

  final finishes = <(String, int, String)>[];

  /// What happened, in order ("insert 2": round 2 is being saved).
  final List<String> events;

  /// While set, saving a round waits for it: a slow database.
  Completer<void>? hold;

  @override
  Future<void> updateEventFinish(
    String eventId,
    int finishedAtRound,
    String totalTime,
  ) async => finishes.add((eventId, finishedAtRound, totalTime));

  @override
  Future<int> insertRound({
    required int matchId,
    required int round,
    required String? eventId,
  }) async {
    events.add('insert $round');
    await hold?.future;
    return round;
  }

  /// Punches per boxer, and the results saved ("BlueBoxer by knockout").
  Map<String, int> counts = {};
  final results = <String>[];

  @override
  Future<Map<String, int>> getEventPunchCounts(String eventId) async => counts;

  @override
  Future<void> updateEventResult(String eventId, MatchResult result) async =>
      results.add(result.text);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// No Bluetooth and no dashboard: every call does nothing.
class FakeBluetooth implements BluetoothManager {
  FakeBluetooth([List<String>? events]) : events = events ?? [];

  final List<String> events;

  @override
  void setMatchInProgress(bool value) {}

  @override
  Future<void> resetServerData() async {}

  @override
  Future<void> sendSystemEvent(
    int roundId,
    String eventType, {
    String? timestamp,
    MatchResult? result,
  }) async {}

  @override
  void setCurrentRoundId(int roundId) => events.add('roundId $roundId');

  @override
  void setCurrentRoundNumber(int number) {}

  @override
  void setCurrentMatchId(int? matchId) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Remembers every "match in progress" switch, in order.
class FlagBluetooth extends FakeBluetooth {
  final flags = <bool>[];

  @override
  void setMatchInProgress(bool value) => flags.add(value);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The timer owns a sound player that talks to the phone; here every such
  // message gets an empty "ok" answer.
  setUp(() {
    TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger
        .allMessagesHandler = (channel, handler, message) async =>
        const StandardMethodCodec().encodeSuccessEnvelope(null);
  });

  // Starts a 1-round game of 30 s and lets it run for about 2 s
  // (well before the last 10 s, where the tick sound plays).
  Future<(TimerState, FakeDb)> startGame() async {
    final db = FakeDb();
    final timer = TimerState()
      ..rounds = 1
      ..totalRounds = 1
      ..roundTime = 30
      ..breakTime = 10;
    timer.initialize(db, FakeBluetooth(), 1, 'event-1');
    timer.startCountdown(() {});
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    return (timer, db);
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 200));

  String mmss(int seconds) =>
      '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}';

  test('End stops counting punches at once, before any wait (#24, choice A)',
      () async {
    final bluetooth = FlagBluetooth();
    final timer = TimerState()
      ..rounds = 1
      ..totalRounds = 1
      ..roundTime = 30
      ..breakTime = 10;
    timer.initialize(FakeDb(), bluetooth, 1, 'event-1');
    timer.startCountdown(() {});
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    expect(bluetooth.flags.last, isTrue);

    timer.endMatchManually(); // no await: what happens in the same instant
    expect(bluetooth.flags.last, isFalse,
        reason: 'a punch reaching the phone a few ms after End is ignored');
    await settle();
  });

  test('a late "Completed" after End does not overwrite the finish', () async {
    final (timer, db) = await startGame();

    // End pressed during round 1.
    final played = timer.roundTime - timer.countdown;
    timer.endMatchManually();
    await settle();
    expect(db.finishes, [('event-1', 1, mmss(played))]);

    // A sensor's "Completed" arrives after the game has already ended.
    timer.endMatch();
    await settle();
    expect(
      db.finishes,
      [('event-1', 1, mmss(played))],
      reason: 'the second end must not save "Round 1 · 00:30" over it',
    );

    timer.dispose();
  });

  test('a "Completed" while the game is running still saves the finish', () async {
    final (timer, db) = await startGame();

    final played = timer.roundTime - timer.countdown;
    timer.endMatch(); // "Completed" from a sensor during round 1
    await settle();
    expect(db.finishes, [('event-1', 1, mmss(played))]);

    timer.dispose();
  });

  group('who won and how', () {
    const blueByKnockout = MatchResult('BlueBoxer', WinMethod.knockout);

    test('the chosen winner is kept, even with fewer punches', () async {
      final (timer, db) = await startGame();
      db.counts = {'BlueBoxer': 36, 'RedBoxer': 41};
      timer.pauseTimer();
      final played = timer.fightTime;
      timer.endMatchManually(blueByKnockout);
      await settle();
      expect(db.results, ['BlueBoxer by knockout']);
      expect(db.finishes, [('event-1', 1, played)]);
      expect(timer.result?.announcement, 'BlueBoxer wins by knockout');
      timer.dispose();
    });

    test('a late "Completed" does not replace the chosen winner', () async {
      final (timer, db) = await startGame();
      db.counts = {'BlueBoxer': 36, 'RedBoxer': 41};
      timer.pauseTimer();
      timer.endMatchManually(blueByKnockout);
      await settle();
      timer.endMatch();
      await settle();
      expect(db.results, ['BlueBoxer by knockout']);
      timer.dispose();
    });

    test('ended by itself: by punch count, or a draw', () async {
      for (final (red, expected) in [(41, 'RedBoxer by punch count'), (36, 'Draw')]) {
        final (timer, db) = await startGame();
        db.counts = {'BlueBoxer': 36, 'RedBoxer': red};
        timer.endMatch();
        await settle();
        expect(db.results, [expected]);
        timer.dispose();
      }
    });

    test('accidental foul: the winner comes from the saved punches', () async {
      final (timer, db) = await startGame();
      db.counts = {'BlueBoxer': 36, 'RedBoxer': 41};
      timer.pauseTimer();
      timer.endMatchManually(
        const MatchResult('BlueBoxer', WinMethod.accidentalFoul),
      );
      await settle();
      expect(db.results, ['RedBoxer after accidental foul']);
      timer.dispose();
    });

    test('a new match forgets the result of the previous one', () async {
      final (timer, db) = await startGame();
      timer.pauseTimer();
      timer.endMatchManually(blueByKnockout);
      await settle();
      timer.initialize(db, FakeBluetooth(), 2, 'event-2');
      expect(timer.result, isNull);
      timer.dispose();
    });

    test('ended in a paused break: the round counts in full', () async {
      final db = FakeDb();
      final timer = TimerState()
        ..rounds = 2
        ..totalRounds = 2
        ..roundTime = 1
        ..breakTime = 30;
      timer.initialize(db, FakeBluetooth(), 1, 'event-1');
      timer.startCountdown(() {});
      for (var i = 0; i < 100 && !timer.isBreak; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      timer.pauseTimer();
      expect(timer.isInBreak, isTrue);
      expect(timer.fightTime, '00:01');
      timer.endMatchManually(blueByKnockout);
      await settle();
      expect(db.finishes, [('event-1', 1, '00:01')]);
      timer.dispose();
    });
  });

  // #25: a sensor counts punches from the Start on, and each punch is saved
  // under the round the phone knows then. So the round is saved first, and
  // only then the Start goes out: a punch never finds no round (roundId 0)
  // or the round before.
  group('the round is saved before its Start goes out (#25)', () {
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    int starts(List<String> events) => events.where((e) => e == 'start').length;

    // A 2-round game of 1 s rounds and a 1 s break; Start is recorded.
    (TimerState, FakeDb, List<String>) twoRounds() {
      final events = <String>[];
      final db = FakeDb(events);
      final timer = TimerState()
        ..rounds = 2
        ..totalRounds = 2
        ..roundTime = 1
        ..breakTime = 1;
      timer.initialize(db, FakeBluetooth(events), 1, 'event-1');
      timer.startCountdown(() => events.add('start'));
      return (timer, db, events);
    }

    test('round 1', () async {
      final events = <String>[];
      final db = FakeDb(events)..hold = Completer<void>();
      final timer = TimerState()
        ..rounds = 1
        ..totalRounds = 1
        ..roundTime = 30
        ..breakTime = 10;
      timer.initialize(db, FakeBluetooth(events), 1, 'event-1');
      timer.startCountdown(() => events.add('start'));

      await settle();
      expect(events, ['insert 1'], reason: 'no Start before the round is saved');
      expect(timer.isPauseButtonDisabled, isTrue, reason: 'not begun yet');
      db.hold!.complete();
      await until(() => starts(events) == 1);
      expect(events, ['insert 1', 'roundId 1', 'start']);
      expect(timer.isPauseButtonDisabled, isFalse);

      timer.dispose();
    });

    test('round 2, after the break', () async {
      final (timer, db, events) = twoRounds();
      await until(() => starts(events) == 1);
      db.hold = Completer<void>(); // round 2 is slow to save
      await until(() => events.contains('insert 2'));

      // Held for over a second: the break's timer must not tick on meanwhile.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(starts(events), 1, reason: 'no Start before round 2 is saved');
      expect(timer.isPauseButtonDisabled, isTrue, reason: 'not begun yet');
      expect(timer.round, 2);
      db.hold!.complete();
      await until(() => starts(events) == 2);
      expect(events.sublist(events.indexOf('insert 2')), [
        'insert 2',
        'roundId 2',
        'start',
      ]);
      expect(timer.isPauseButtonDisabled, isFalse);

      timer.dispose();
    });

    test('End pressed while round 2 is being saved: no Start', () async {
      final (timer, db, events) = twoRounds();
      await until(() => starts(events) == 1);
      db.hold = Completer<void>();
      await until(() => events.contains('insert 2'));

      timer.endMatchManually();
      await settle();
      db.hold!.complete();
      await settle();
      expect(starts(events), 1, reason: 'the match ended: no round 2');

      timer.dispose();
    });
  });

  // Rebuilding the match screen right after Pause held back the second
  // sensor's command (the Bluetooth plugin passes commands one at a time).
  // The clock still stops at once; only the redraw waits for the send.
  group('Pause/Resume: the screen is redrawn after the commands left (#26)', () {
    test('Pause stops the clock at once and redraws when the send is done', () async {
      final (timer, _) = await startGame();
      var redraws = 0;
      timer.addListener(() => redraws++);
      final sent = Completer<void>();

      timer.pauseTimer(redraw: false);
      final done = timer.redrawAfter(sent.future, limit: const Duration(seconds: 5));
      final at = timer.countdown;
      expect(timer.isPaused, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(timer.countdown, at, reason: 'no tick while the commands are on their way');
      expect(redraws, 0, reason: 'no rebuild before the commands left');

      sent.complete();
      await done;
      expect(redraws, 1);
      timer.dispose();
    });

    test('a send that never ends, or fails, still redraws', () async {
      final (timer, _) = await startGame();
      var redraws = 0;
      timer.addListener(() => redraws++);

      timer.pauseTimer(redraw: false);
      final stuck = timer.redrawAfter(
        Completer<void>().future,
        limit: const Duration(milliseconds: 100),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(redraws, 0);
      await stuck;
      expect(redraws, 1, reason: 'redrawn at the limit');

      await expectLater(
        timer.redrawAfter(Future<void>.error(StateError('write failed'))),
        throwsStateError,
      );
      expect(redraws, 2, reason: 'redrawn even when the send fails');
      timer.dispose();
    });

    test('Resume redraws right after the send, not at the next tick', () async {
      final (timer, _) = await startGame();
      timer.pauseTimer();
      var redraws = 0;
      timer.addListener(() => redraws++);
      final sent = Completer<void>();

      timer.resumeTimer();
      final done = timer.redrawAfter(sent.future);
      expect(timer.isPaused, isFalse);
      expect(redraws, 0);
      sent.complete();
      await done;
      expect(redraws, 1);
      timer.dispose();
    });

    test('pauseTimer() on its own still redraws at once', () async {
      final (timer, _) = await startGame();
      var redraws = 0;
      timer.addListener(() => redraws++);
      timer.pauseTimer();
      expect(redraws, 1);
      timer.dispose();
    });
  });
}
