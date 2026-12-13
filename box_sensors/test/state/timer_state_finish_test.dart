// Checks how a game's finish (round + fight time) is saved when it ends,
// and that a late "Completed" from a sensor does not overwrite it.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/state/timer_state.dart';

/// Records every finish the timer saves; no real database.
class FakeDb implements DatabaseHelper {
  final finishes = <(String, int, String)>[];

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
  }) async => 1;

  @override
  Future<Map<String, int>> getEventPunchCounts(String eventId) async => {};

  @override
  Future<void> updateCurrentEventWinner(String eventId, String winner) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// No Bluetooth and no dashboard: every call does nothing.
class FakeBluetooth implements BluetoothManager {
  @override
  Future<void> resetServerData() async {}

  @override
  Future<void> sendSystemEvent(
    int roundId,
    String eventType, {
    String? timestamp,
  }) async {}

  @override
  void setCurrentRoundId(int roundId) {}

  @override
  void setCurrentRoundNumber(int number) {}

  @override
  void setCurrentMatchId(int? matchId) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
}
