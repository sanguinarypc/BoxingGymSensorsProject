// #31: the last log line after 3 failed sends to the web dashboard must say
// whether the punch may still have reached the server (no reply in time) or
// surely did not (connection refused / server error).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/services/data_distribution_service.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  group('Change result', () {
    Future<DashboardUpdate> change(http.Client client) => http.runWithClient(
      () => DataDistributionService(_FakeDb()).updateResult(
        startedAt: 1797703864000,
        blue: 250,
        red: 249,
        result: const MatchResult('RedBoxer', WinMethod.disqualification),
      ),
      () => client,
    );

    test('sends the match, the new result and the key', () async {
      SharedPreferences.setMockInitialValues({
        'dashboardKey:https://dashboard.test/api/data': 'test-key',
      });
      late http.Request sent;
      final update = await change(
        MockClient((request) async {
          sent = request;
          return http.Response('{"success":true}', 200);
        }),
      );
      expect(update, DashboardUpdate.updated);
      expect(sent.method, 'POST');
      expect('${sent.url}', 'https://dashboard.test/api/result');
      expect(sent.headers['X-Dashboard-Key'], 'test-key');
      expect(jsonDecode(sent.body), {
        'startedAt': 1797703864000,
        'blue': 250,
        'red': 249,
        'winner': 'RedBoxer',
        'winMethod': 'DSQ',
      });
    });

    for (final (status, update) in [
      (401, DashboardUpdate.wrongKey),
      (404, DashboardUpdate.notFound),
      (500, DashboardUpdate.noAnswer),
    ]) {
      test('answer $status: ${update.name}', () async {
        expect(
          await change(MockClient((_) async => http.Response('', status))),
          update,
        );
      });
    }

    test('no internet: no answer', () async {
      expect(
        await change(MockClient((_) async => throw http.ClientException('x'))),
        DashboardUpdate.noAnswer,
      );
    });
  });
}
