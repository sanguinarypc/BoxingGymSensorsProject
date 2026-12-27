// End Match (25/12/2026): Pause first, then who won and how; walkover before
// the start; a saved result can be changed later in Game Events.
import 'dart:convert';

import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/models/sensor_data.dart';
import 'package:box_sensors/screens/connect_home_screen.dart';
import 'package:box_sensors/screens/select_match_event_type_screen.dart';
import 'package:box_sensors/screens/start_match_screen.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/state/timer_state.dart';
import 'package:box_sensors/utils/device_config.dart';
import 'package:box_sensors/widgets/round_controls_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps the games in a list; no real database.
class FakeDb implements DatabaseHelper {
  final events = <Map<String, dynamic>>[];
  Map<String, int> counts = {'BlueBoxer': 36, 'RedBoxer': 41};

  @override
  Future<Map<String, dynamic>?> fetchSettings() async => {
    'secondsBeforeRoundBegins': 1,
    'fsrSensitivity': 800,
    'fsrThreshold': 200,
    'roundTime': 1,
    'breakTime': 10,
  };

  @override
  Future<String> insertEvent({required int matchId, MatchResult? result}) async {
    events.add({
      'id': 'event-${events.length + 1}',
      'timestamp': 0,
      'winner': result?.winner ?? '',
      'winMethod': result?.method?.code,
      'finishedAtRound': null,
      'totalTime': null,
    });
    return events.last['id'] as String;
  }

  @override
  Future<int> insertRound({
    required int matchId,
    required int round,
    required String? eventId,
  }) async => round;

  Map<String, dynamic> _event(String id) =>
      events.firstWhere((e) => e['id'] == id);

  @override
  Future<void> updateEventFinish(String id, int round, String time) async =>
      _event(id).addAll({'finishedAtRound': round, 'totalTime': time});

  @override
  Future<void> updateEventResult(String id, MatchResult result) async =>
      _event(id).addAll({
        'winner': result.winner,
        'winMethod': result.method?.code,
      });

  @override
  Future<Map<String, int>> getEventPunchCounts(String eventId) async => counts;

  @override
  Future<List<Map<String, dynamic>>> fetchEventsByMatchId(int matchId) async =>
      events;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Records what is sent to the sensors and to the dashboard.
class RecordingBluetooth extends BluetoothManager {
  final sent = <String>[];
  final dashboard = <String>[];

  @override
  Future<void> sendMessageToAllConnectedDevices(String message) async =>
      sent.add(message);

  @override
  Future<void> resetServerData() async => dashboard.add('reset');

  @override
  Future<void> sendSystemEvent(
    int roundId,
    String eventType, {
    String? timestamp,
    MatchResult? result,
  }) async => dashboard.add('$eventType ${result?.method?.code}');
}

const match = {
  'id': 1,
  'matchName': 'Test',
  'rounds': 1,
  'roundTime': 1,
  'breakTime': 10,
};
const endCommand = '{"RoundStatusCommand":{"Command":5}}';

void main() {
  late FakeDb db;
  late RecordingBluetooth bluetooth;
  late TimerState timer;
  // Each request to keep the screen on (true) or let it sleep (false).
  late List<bool> screenOn;

  setUp(() {
    screenOn = [];
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding
        .instance
        .defaultBinaryMessenger
        .allMessagesHandler = (channel, handler, message) async {
      if (channel.endsWith('WakelockPlusApi.toggle')) {
        // The message ends with the bool: 1 is true, 2 is false.
        screenOn.add(message!.getUint8(message.lengthInBytes - 1) == 1);
        return const StandardMessageCodec().encodeMessage([null]);
      }
      // The sound players; the system channels keep their own answers.
      return channel.startsWith('xyz.luan')
          ? const StandardMethodCodec().encodeSuccessEnvelope(null)
          : handler?.call(message);
    };
    db = FakeDb();
    bluetooth = RecordingBluetooth();
    // The tests' own clock: it moves with tester.pump.
    timer = TimerState(
      nowMs: () => TestWidgetsFlutterBinding.instance.clock
          .now()
          .millisecondsSinceEpoch,
    );
  });

  Future<void> show(
    WidgetTester tester,
    Widget screen, {
    Size size = const Size(360, 780),
    double textScale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseHelperProvider.overrideWithValue(db),
          bluetoothManagerProvider.overrideWith((ref) => bluetooth),
          timerStateProvider.overrideWith((ref) => timer),
        ],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: screen,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  // Taps and lets a sheet open or close.
  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> startMatch(WidgetTester tester) async {
    await tap(tester, 'Start Match');
    expect(find.text('Get Ready!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(timer.isRunning, isTrue);
    await tester.pump(const Duration(seconds: 1));
  }

  const screen = StartMatchScreen(match: match);

  testWidgets('Pause, End, winner, method: saved, and End sent once', (
    tester,
  ) async {
    await show(tester, screen);
    expect(find.text('Pause Match'), findsNothing);
    await startMatch(tester);
    expect(find.text('End Match'), findsNothing);
    expect(find.text('End\nMatch'), findsNothing, reason: 'only in a pause');
    expect(find.text('Pause to end the match'), findsOneWidget);
    expect(find.text('Walkover'), findsNothing);

    await tap(tester, 'Pause Match');
    expect(find.textContaining('Paused – Round 1'), findsOneWidget);
    await tap(tester, 'End\nMatch');
    expect(find.text('Who won?'), findsOneWidget);
    await tap(tester, 'BlueBoxer');
    expect(find.text('How did BlueBoxer win?'), findsOneWidget);
    expect(find.text('Misconduct'), findsNothing, reason: 'decided later');
    expect(bluetooth.sent, isNot(contains(endCommand)));
    expect(timer.isPaused, isTrue, reason: 'nothing ends before the answer');

    await tap(tester, 'Knockout');
    expect(find.text('BlueBoxer wins by knockout'), findsOneWidget);
    expect(find.text('Start Match'), findsOneWidget);
    expect(bluetooth.sent.where((m) => m == endCommand).length, 1);
    expect(bluetooth.dashboard, ['reset', 'RoundStart null', 'MatchEnd KO']);
    expect(db.events.single['winner'], 'BlueBoxer');
    expect(db.events.single['winMethod'], 'KO');
    expect(db.events.single['finishedAtRound'], 1);
  });

  testWidgets('Back to match: nothing saved or sent, and Resume goes on', (
    tester,
  ) async {
    await show(tester, screen);
    await startMatch(tester);
    await tap(tester, 'Pause Match');
    final at = timer.countdown;
    await tap(tester, 'End\nMatch');
    await tap(tester, 'RedBoxer');
    await tap(tester, 'Back');
    await tap(tester, 'Back to match');
    expect(timer.isPaused, isTrue);
    expect(timer.countdown, at);
    expect(bluetooth.sent, isNot(contains(endCommand)));
    expect(db.events.single['winner'], '');

    await tap(tester, 'Resume Match');
    expect(timer.isRunning, isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(timer.countdown, lessThan(at));
    timer.endMatch();
    await tester.pump();
  });

  testWidgets('"Completed" while asking: the sheet closes, punches decide', (
    tester,
  ) async {
    await show(tester, screen);
    await startMatch(tester);
    await tap(tester, 'Pause Match');
    await tap(tester, 'End\nMatch');
    timer.endMatch();
    await tester.pumpAndSettle();
    expect(find.text('Who won?'), findsNothing);
    expect(find.byType(StartMatchScreen), findsOneWidget);
    expect(find.text('RedBoxer wins by punch count'), findsOneWidget);
    expect(db.events.single['winMethod'], 'WP');
  });

  testWidgets('A match that runs out of time asks nothing', (tester) async {
    await show(tester, screen);
    await startMatch(tester);
    for (var i = 0; i < 62; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(timer.isEndMatch, isTrue);
    expect(find.text('Who won?'), findsNothing);
    expect(find.text('RedBoxer wins by punch count'), findsOneWidget);
  });

  testWidgets('The screen stays on from Start to the end, also in a pause', (
    tester,
  ) async {
    await show(tester, screen);
    expect(screenOn, isEmpty);
    await tap(tester, 'Start Match');
    expect(find.text('Get Ready!'), findsOneWidget);
    expect(screenOn, [true], reason: 'already in the countdown');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tap(tester, 'Pause Match');
    expect(screenOn, [true]);
    timer.endMatch();
    await tester.pump();
    await tester.pump();
    expect(screenOn, [true, false]);

    // A second match on the same screen (a tap right after the buttons change
    // is ignored).
    await tester.pump(const Duration(seconds: 1));
    await startMatch(tester);
    expect(screenOn, [true, false, true]);
    timer.endMatch();
    await tester.pump();
    await tester.pump();
    expect(screenOn, [true, false, true, false]);
  });

  testWidgets('Android Back does nothing from Start to the end of the match, '
      'and closes the app as before outside it (#38)', (tester) async {
    var closed = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') closed++;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Wide: the test font is wider than the real one.
    await show(tester, const ConnectHomeScreen(), size: const Size(1000, 2000));
    // The Games tab, as in the app: the match screen opens inside it.
    final tabs = find.byType(Navigator, skipOffstage: false);
    await tester.tap(find.text('Games').last);
    await tester.pump();
    tester
        .stateList<NavigatorState>(tabs)
        .elementAt(2) // the app's own one, Connect, Games
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // A swipe from just inside the left edge opens the side menu.
    Future<void> swipeMenu() async {
      await tester.dragFrom(const Offset(10, 1000), const Offset(400, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await swipeMenu();
    tester.takeException(); // the test font is too wide for the menu
    expect(find.byType(Drawer), findsOneWidget, reason: 'no match yet');
    await back(); // closes only the menu
    expect(find.byType(Drawer), findsNothing);

    await back();
    expect(closed, 1, reason: 'no match yet: as before');

    await tap(tester, 'Start Match');
    await back();
    expect(find.text('Get Ready!'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(timer.isRunning, isTrue);
    expect(find.byType(ConnectHomeScreen), findsOneWidget);

    await back();
    await swipeMenu();
    expect(find.byType(Drawer), findsNothing, reason: 'match running');
    expect(timer.isRunning, isTrue);
    await tap(tester, 'Pause Match');
    await back();
    await swipeMenu();
    expect(find.byType(Drawer), findsNothing, reason: 'match paused');
    expect(timer.isPaused, isTrue);
    expect(find.byType(StartMatchScreen), findsOneWidget);
    expect(closed, 1, reason: 'nothing closed during the match');

    await tap(tester, 'End\nMatch');
    await back(); // closes only the question
    expect(find.text('Who won?'), findsNothing);
    expect(timer.isPaused, isTrue);
    await tap(tester, 'End\nMatch');
    await tester.tap(find.text('BlueBoxer').last); // not the devices bar
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tap(tester, 'Knockout');
    await back();
    expect(closed, 2, reason: 'the match is over: as before');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Leaving the match screen lets the phone sleep again', (
    tester,
  ) async {
    await show(tester, screen);
    await startMatch(tester);
    await tester.pumpWidget(const SizedBox());
    expect(screenOn, [true, false]);
  });

  testWidgets('Walkover after another match: saved, sent only to the dashboard', (
    tester,
  ) async {
    // What the previous match left behind.
    timer.initialize(db, bluetooth, 9, null);
    timer.endMatch();
    bluetooth.sensorDataList.add(
      SensorData(
        device: 'BlueBoxer',
        punchBy: 'RedBoxer',
        punchCount: '1',
        timestamp: '00:00:01',
        sensorValue: '900',
      ),
    );
    bluetooth.dashboard.clear();

    await show(tester, screen);
    expect(find.text('Round 1: 0s left'), findsOneWidget);
    expect(find.text('No Sensor(s) data.'), findsOneWidget);
    await tap(tester, 'Walkover');
    await tap(tester, 'RedBoxer');
    expect(find.text('RedBoxer wins by walkover'), findsOneWidget);
    expect(find.text('Walkover'), findsNothing);
    expect(db.events.single['winMethod'], 'WO');
    expect(bluetooth.sent, isEmpty);
    expect(bluetooth.dashboard, ['reset', 'MatchEnd WO']);
  });

  testWidgets('Get Ready after another match does not say "Match Ended"', (
    tester,
  ) async {
    // What the previous match left behind.
    timer.initialize(db, bluetooth, 9, null);
    timer.endMatch();

    await show(tester, screen);
    await tap(tester, 'Start Match');
    expect(find.text('Get Ready!'), findsOneWidget);
    expect(find.textContaining('Match Ended'), findsNothing);
    expect(find.text('Round 1: 0s left'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(timer.isRunning, isTrue);
    expect(find.text('Round 1: 0s left'), findsNothing, reason: 'clock runs');
    expect(find.textContaining('Round 1: '), findsOneWidget);
    await tap(tester, 'Pause Match');
    await tap(tester, 'End\nMatch');
    await tap(tester, 'BlueBoxer');
    await tap(tester, 'Knockout');

    // Start again without leaving the screen.
    await tap(tester, 'Start Match');
    expect(find.text('Get Ready!'), findsOneWidget);
    expect(find.text('Round 1: 0s left'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(timer.isRunning, isTrue);
  });

  testWidgets('A second tap right after the buttons change is ignored', (
    tester,
  ) async {
    var resumed = 0;
    Widget card({required bool paused}) => MaterialApp(
      home: RoundControlsCard(
        theme: ThemeData(),
        isStartDisabled: true,
        isEndDisabled: false,
        isPauseDisabled: paused,
        isResumeDisabled: !paused,
        onStart: () {},
        onEnd: () {},
        onPause: () {},
        onResume: () => resumed++,
      ),
    );
    await tester.pumpWidget(card(paused: false));
    await tester.pumpWidget(card(paused: true));
    await tester.tap(find.text('Resume Match'), warnIfMissed: false);
    expect(resumed, 0);
    await tester.pump(RoundControlsCard.tapGuard);
    await tester.tap(find.text('Resume Match'));
    expect(resumed, 1);
  });

  // Every answer, from the button to what Game Events writes.
  for (final (path, text) in [
    (['BlueBoxer', 'Referee stoppage'], 'BlueBoxer by referee stoppage'),
    (['BlueBoxer', 'Injury'], 'BlueBoxer by injury stoppage'),
    (['RedBoxer', 'Gave up'], 'RedBoxer by abandonment'),
    (['RedBoxer', 'Disqualification'], 'RedBoxer by disqualification'),
    (['RedBoxer', 'Misconduct'], 'RedBoxer after misconduct'),
    (['By punch count', 'Stopped early'], 'RedBoxer by punch count'),
    (['By punch count', 'Accidental foul'], 'RedBoxer after accidental foul'),
    (['No winner', 'Double knockout'], 'None (double knockout)'),
    (['No winner', 'Both disqualified'], 'None (both disqualified)'),
    (['No winner', 'Match cancelled'], 'None (match cancelled)'),
  ]) {
    testWidgets('Change result: $text', (tester) async {
      await db.insertEvent(
        matchId: 1,
        result: const MatchResult('BlueBoxer', WinMethod.knockout),
      );
      db.events.single.addAll({'finishedAtRound': 1, 'totalTime': '00:36'});
      await show(tester, const SelectMatchEventTypeScreen(match: match));
      Finder winner(String text) =>
          find.textContaining('Winner:  $text', findRichText: true);
      expect(winner('BlueBoxer by knockout'), findsOneWidget);

      await tap(tester, 'Change result');
      expect(find.text('Now: BlueBoxer by knockout'), findsOneWidget);
      for (final step in path) {
        await tap(tester, step);
      }
      expect(find.text('Change result?'), findsOneWidget);
      expect(winner('BlueBoxer by knockout'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Change result'));
      await tester.pumpAndSettle();
      expect(winner(text), findsOneWidget);
      expect(find.textContaining('Round 1 of 1 · Time 00:36'), findsOneWidget);
    });
  }

  testWidgets('Change result: the list stays where it was', (tester) async {
    for (var i = 0; i < 30; i++) {
      await db.insertEvent(
        matchId: 1,
        result: const MatchResult('BlueBoxer', WinMethod.knockout),
      );
    }
    await show(tester, const SelectMatchEventTypeScreen(match: match));
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pump();
    double offset() =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;
    final before = offset();
    expect(before, greaterThan(1000));
    await tester.tap(find.text('Change result').at(1));
    await tester.pumpAndSettle();
    await tap(tester, 'RedBoxer');
    await tap(tester, 'Knockout');
    await tester.tap(find.widgetWithText(FilledButton, 'Change result'));
    await tester.pumpAndSettle();
    expect(offset(), before);
    expect(
      find.text('Winner:  RedBoxer by knockout', findRichText: true),
      findsOneWidget,
    );
    expect(db.events.where((e) => e['winner'] == 'RedBoxer').length, 1);
  });

  testWidgets('Change result: Cancel keeps the result', (tester) async {
    await db.insertEvent(
      matchId: 1,
      result: const MatchResult('BlueBoxer', WinMethod.walkover),
    );
    await show(tester, const SelectMatchEventTypeScreen(match: match));
    expect(find.text('Finished: Not started'), findsOneWidget);
    await tap(tester, 'Change result');
    await tap(tester, 'RedBoxer');
    await tap(tester, 'Cancel');
    expect(db.events.single['winner'], 'BlueBoxer');
  });

  testWidgets('Change result: goes to the dashboard, Retry after no answer', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'dashboardKey:${DeviceConfig.webServerUrl}': 'test-key',
    });
    final sent = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      sent.add(jsonDecode(request.body) as Map<String, dynamic>);
      if (sent.length == 1) throw http.ClientException('No internet');
      return http.Response('{}', 200);
    });
    await http.runWithClient(() async {
      await db.insertEvent(
        matchId: 1,
        result: const MatchResult('BlueBoxer', WinMethod.knockout),
      );
      await show(tester, const SelectMatchEventTypeScreen(match: match));
      await tap(tester, 'Change result');
      await tap(tester, 'RedBoxer');
      await tap(tester, 'Disqualification');
      expect(sent, isEmpty); // Not before the confirmation.
      await tester.tap(find.widgetWithText(FilledButton, 'Change result'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No answer from the dashboard.'), findsOne);
      expect(db.events.single['winner'], 'RedBoxer'); // Saved all the same.
      await tester.pump(const Duration(minutes: 5)); // It waits for the user.
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOne);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.textContaining('The dashboard is updated too.'), findsOne);
      expect(find.text('Retry'), findsNothing);
      expect(sent, hasLength(2));
      expect(sent.first, sent.last);
      expect(sent.last, {
        'startedAt': 0,
        'blue': 36,
        'red': 41,
        'winner': 'RedBoxer',
        'winMethod': 'DSQ',
      });
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.byType(SnackBar), findsNothing);
    }, () => client);
  });

  testWidgets('Change result: the Retry message closes with X or on leaving', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'dashboardKey:${DeviceConfig.webServerUrl}': 'test-key',
    });
    final client = MockClient(
      (_) async => throw http.ClientException('No internet'),
    );
    await http.runWithClient(() async {
      await db.insertEvent(
        matchId: 1,
        result: const MatchResult('BlueBoxer', WinMethod.knockout),
      );
      await show(tester, const SelectMatchEventTypeScreen(match: match));
      Future<void> change() async {
        await tap(tester, 'Change result');
        await tap(tester, 'RedBoxer');
        await tap(tester, 'Knockout');
        await tester.tap(find.widgetWithText(FilledButton, 'Change result'));
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsOne);
      }

      await change();
      await tester.tap(find.text('Retry')); // Still no internet: it stays.
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOne);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);

      await change();
      var navigator = tester.state<NavigatorState>(
        find.byType(Navigator).last,
      );
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
      navigator.pop();
      await tester.pumpAndSettle();

      await change(); // The whole app closes with the message open.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await show(tester, const SelectMatchEventTypeScreen(match: match));

      await change();
      navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
      navigator.pushReplacement(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
    }, () => client);
  });

  testWidgets('Change result: without a key the dashboard is not mentioned', (
    tester,
  ) async {
    await db.insertEvent(
      matchId: 1,
      result: const MatchResult('BlueBoxer', WinMethod.knockout),
    );
    await show(tester, const SelectMatchEventTypeScreen(match: match));
    await tap(tester, 'Change result');
    await tap(tester, 'RedBoxer');
    await tap(tester, 'Knockout');
    await tester.tap(find.widgetWithText(FilledButton, 'Change result'));
    await tester.pumpAndSettle();
    expect(find.text('Result changed.'), findsOne);
  });

  testWidgets('A game saved before the method was kept looks as before', (
    tester,
  ) async {
    db.events.add({
      'id': 'old',
      'timestamp': 0,
      'winner': 'RedBoxer',
      'finishedAtRound': null,
    });
    await show(tester, const SelectMatchEventTypeScreen(match: match));
    expect(find.text('Winner:  RedBoxer', findRichText: true), findsOneWidget);
    expect(find.text('Finished: —'), findsOneWidget);
  });

  // An overflow fails the test by itself. The app keeps letters at x1 on phones
  // and up to x1.2 on tablets (my_app.dart).
  for (final (name, size, scales) in [
    ('Honor', const Size(360, 780), [1.0]),
    ('small iPhone', const Size(375, 667), [1.0]),
    ('iPhone', const Size(402, 874), [1.0]),
    ('tablet, landscape', const Size(1280, 800), [1.0, 1.2]),
  ]) {
    for (final scale in scales) {
      testWidgets('Fits: $name, letters x$scale', (tester) async {
        await show(tester, screen, size: size, textScale: scale);
        await tap(tester, 'Walkover');
        await tap(tester, 'Back');
        await startMatch(tester);
        await tap(tester, 'Pause Match');
        await tap(tester, 'End\nMatch');
        for (final (open, back) in [
          ('BlueBoxer', 'Back'),
          ('By punch count', 'Back'),
          ('No winner', 'Back'),
        ]) {
          await tap(tester, open);
          await tap(tester, back);
        }
        await tap(tester, 'Back to match');
        timer.endMatch();
        await tester.pump();
      });
    }
  }
}
