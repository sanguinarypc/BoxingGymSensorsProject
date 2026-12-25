// #31: the last log line after 3 failed sends to the web dashboard must say
// whether the punch may still have reached the server (no reply in time) or
// surely did not (connection refused / server error).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:box_sensors/services/data_distribution_service.dart';
import 'package:box_sensors/services/database_helper.dart';

/// Only the web server address; no real database.
class _FakeDb implements DatabaseHelper {
  @override
  Future<Map<String, dynamic>?> fetchSettings() async => {
    'webServerUrl': 'https://dashboard.test/api/data',
  };

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late List<String> log;

  /// Sends one punch with [client] and lets the fake clock run past all
  /// 3 tries (3 × 5 s timeout + 1 s + 2 s waits).
  Future<void> sendWith(WidgetTester tester, http.Client client) async {
    log = [];
    final originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => log.add(message ?? '');
    final service = DataDistributionService(_FakeDb());
    final done = http.runWithClient(
      () => service.sendToWebServer(
        deviceStr: 'BlueBoxer',
        oppositeDevice: 'RedBoxer',
        punchCount: '7',
        timestamp: '00:00:03',
        sensorValue: '900',
        roundId: 1,
      ),
      () => client,
    );
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await done;
    debugPrint = originalDebugPrint;
  }

  String lastLine() => log.lastWhere((l) => l.contains('Gave up'));

  testWidgets('no reply in time: says the server may still have it', (
    tester,
  ) async {
    await sendWith(
      tester,
      MockClient((_) => Completer<http.Response>().future),
    );
    expect(log.where((l) => l.contains('Send attempt')), hasLength(3));
    expect(lastLine(), contains('Gave up after 3 attempts'));
    expect(lastLine(), contains('may still have stored it'));
    expect(lastLine(), startsWith('⚠️'));
  });

  testWidgets('connection refused: says it was not stored', (tester) async {
    await sendWith(
      tester,
      MockClient((_) async => throw http.ClientException('Connection refused')),
    );
    expect(lastLine(), contains('Gave up after 3 attempts'));
    expect(lastLine(), contains('did not store it'));
    expect(lastLine(), startsWith('❌'));
  });

  testWidgets('server error every time: says it was not stored', (
    tester,
  ) async {
    await sendWith(tester, MockClient((_) async => http.Response('busy', 503)));
    expect(lastLine(), contains('did not store it'));
  });

  testWidgets('one try timed out, the others refused: may still have it', (
    tester,
  ) async {
    var tries = 0;
    await sendWith(
      tester,
      MockClient((_) {
        tries++;
        if (tries == 1) return Completer<http.Response>().future;
        throw http.ClientException('Connection refused');
      }),
    );
    expect(lastLine(), contains('may still have stored it'));
  });

  testWidgets('a reply on the 2nd try: no "Gave up" line', (tester) async {
    var tries = 0;
    await sendWith(
      tester,
      MockClient((_) async {
        tries++;
        if (tries == 1) throw http.ClientException('Connection refused');
        return http.Response('ok', 200);
      }),
    );
    expect(log.where((l) => l.contains('Gave up')), isEmpty);
    expect(log.last, contains('Data sent to Web Server successfully'));
  });
}
