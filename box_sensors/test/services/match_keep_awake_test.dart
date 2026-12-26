// The match clock in the background on iPhone (#33): a quiet spell is broken
// by a question to a sensor, which answers; Android never does it.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:box_sensors/services/match_keep_awake.dart';

void main() {
  late List<String> asked;
  late List<String> devices;
  late bool needed;
  late Future<void> Function(String) answer;
  late MatchKeepAwake keep;

  setUp(() {
    asked = [];
    devices = ['BlueBoxer', 'RedBoxer'];
    needed = true;
    answer = (_) async => keep.heard();
    keep = MatchKeepAwake(
      needed: () => needed,
      connected: () => devices,
      ask: (d) {
        asked.add(d);
        return answer(d);
      },
    );
  });

  void on(
    TargetPlatform platform,
    String name,
    Future<void> Function(WidgetTester) body,
  ) => testWidgets(name, (tester) async {
    debugDefaultTargetPlatformOverride = platform;
    keep.start();
    try {
      await body(tester);
    } finally {
      keep.stop();
      debugDefaultTargetPlatformOverride = null;
    }
  });

  Future<void> seconds(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  on(TargetPlatform.android, 'Android: never asks', (tester) async {
    await seconds(tester, 120);
    expect(asked, isEmpty);
  });

  on(TargetPlatform.iOS, 'iPhone, quiet 2-minute break: every 3 s',
      (tester) async {
    await seconds(tester, 120);
    expect(asked, List.filled(40, 'BlueBoxer'));
  });

  on(TargetPlatform.iOS, 'Punches keep coming: never asks', (tester) async {
    for (var i = 0; i < 30; i++) {
      await seconds(tester, 2);
      keep.heard();
    }
    expect(asked, isEmpty);
  });

  on(TargetPlatform.iOS, 'On screen or match paused: never asks; then at '
      'once in the background', (tester) async {
    needed = false;
    await seconds(tester, 60);
    expect(asked, isEmpty);
    needed = true;
    await seconds(tester, 1);
    expect(asked, ['BlueBoxer']);
  });

  on(TargetPlatform.iOS, 'No answer: the other sensor a second later, and on',
      (tester) async {
    answer = (_) async {}; // sent, but nothing comes back
    await seconds(tester, 6);
    expect(asked, ['BlueBoxer', 'RedBoxer', 'BlueBoxer', 'RedBoxer']);
  });

  on(TargetPlatform.iOS, 'A question that cannot be sent: same',
      (tester) async {
    answer = (_) async => throw 'off';
    await seconds(tester, 4);
    expect(asked, ['BlueBoxer', 'RedBoxer']);
  });

  on(TargetPlatform.iOS, 'A question still being sent is not sent again',
      (tester) async {
    answer = (_) => Completer<void>().future;
    await seconds(tester, 20);
    expect(asked, ['BlueBoxer', 'RedBoxer']);
  });

  on(TargetPlatform.iOS, 'No sensor connected: no error', (tester) async {
    devices = [];
    await seconds(tester, 5);
    expect(asked, isEmpty);
  });

  on(TargetPlatform.iOS, 'Match over: stops', (tester) async {
    keep.stop();
    await seconds(tester, 60);
    expect(asked, isEmpty);
  });
}
