// The match clock follows the phone's clock (#33): right again after iOS had
// the app suspended, and otherwise the same as counting second by second.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:box_sensors/state/timer_state.dart';

import 'timer_state_finish_test.dart' show FakeBluetooth, FakeDb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late int skipped; // ms the phone's clock moved with the app suspended
  late TimerState timer;
  late List<String> log;

  setUp(() {
    TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger
        .allMessagesHandler = (channel, handler, message) async =>
        const StandardMethodCodec().encodeSuccessEnvelope(null);
    skipped = 0;
    log = [];
    timer = TimerState(
      nowMs: () =>
          TestWidgetsFlutterBinding.instance.clock
              .now()
              .millisecondsSinceEpoch +
          skipped,
    )
      ..rounds = 2
      ..totalRounds = 2
      ..roundTime = 20
      ..breakTime = 10;
  });

  Future<void> start(WidgetTester tester) async {
    timer.initialize(FakeDb(log), FakeBluetooth(log), 1, 'event-1');
    timer.startCountdown(() => log.add('Start sent'));
    await tester.pump();
  }

  Future<void> seconds(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  String now() => timer.isEndMatch
      ? 'ended'
      : '${timer.isInBreak ? 'break' : 'round'} ${timer.round}: '
            '${timer.countdown}';

  testWidgets('Suspended in a round: right on the next tick', (tester) async {
    await start(tester);
    await seconds(tester, 3);
    expect(now(), 'round 1: 17');
    skipped = 10000;
    await seconds(tester, 1);
    expect(now(), 'round 1: 6');
    await seconds(tester, 1);
    expect(now(), 'round 1: 5');
    timer.dispose();
  });

  testWidgets('Suspended over the end of a round: the break is on time',
      (tester) async {
    await start(tester);
    await seconds(tester, 15);
    skipped = 9000; // 15 + 1 + 9 = 25 s; the round took 21 (0 is shown too)
    await seconds(tester, 1);
    expect(now(), 'break 1: 6');
    await seconds(tester, 1);
    expect(now(), 'break 1: 5');
    timer.dispose();
  });

  testWidgets('Suspended over the whole break: round 2 starts, in full, once',
      (tester) async {
    await start(tester);
    await seconds(tester, 15);
    skipped = 300000;
    await seconds(tester, 2);
    await tester.pump();
    expect(now(), 'round 2: 20');
    expect(log.where((e) => e == 'Start sent'), hasLength(2));
    timer.dispose();
  });

  testWidgets('Suspended over the end of the match: it ends', (tester) async {
    timer.rounds = 1;
    await start(tester);
    await seconds(tester, 5);
    skipped = 60000;
    await seconds(tester, 1);
    expect(now(), 'ended');
    timer.dispose();
  });

  testWidgets('Paused: time passes, the clock does not', (tester) async {
    await start(tester);
    await seconds(tester, 4);
    timer.pauseTimer();
    skipped = 60000;
    await seconds(tester, 5);
    expect(now(), 'round 1: 16');
    timer.resumeTimer();
    await seconds(tester, 1);
    expect(now(), 'round 1: 15');
    timer.dispose();
  });

  testWidgets("The phone's clock is set back an hour: goes on by seconds",
      (tester) async {
    await start(tester);
    await seconds(tester, 4);
    skipped = -3600000;
    await seconds(tester, 2);
    expect(now(), 'round 1: 14');
    timer.dispose();
  });
}
