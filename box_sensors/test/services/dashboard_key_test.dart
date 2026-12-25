// The dashboard key (25/12/2026): our live dashboard shows only its owner's
// matches. Without the key the app sends nothing to it; the key goes only to
// the address it was saved for, and is never printed.
import 'package:box_sensors/models/match_result.dart';
import 'package:box_sensors/services/dashboard_key.dart';
import 'package:box_sensors/services/data_distribution_service.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/utils/device_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _live = DeviceConfig.webServerUrl;
const _other = 'http://192.168.1.3:3000/api/data';

class _FakeDb implements DatabaseHelper {
  _FakeDb(this.url);
  final String? url;

  @override
  Future<Map<String, dynamic>?> fetchSettings() async => {'webServerUrl': url};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Clears the dashboard at [url] and sends a punch; returns the requests.
  Future<List<http.Request>> play(String? url, {int status = 200}) async {
    final requests = <http.Request>[];
    final service = DataDistributionService(_FakeDb(url));
    await http.runWithClient(
      () async {
        await service.resetServerData();
        await service.sendToWebServer(
          deviceStr: 'System',
          oppositeDevice: 'System',
          punchCount: '0',
          timestamp: '00:00:00',
          sensorValue: 'MatchEnd',
          roundId: 1,
          result: const MatchResult('BlueBoxer', WinMethod.knockout),
        );
      },
      () => MockClient((request) async {
        requests.add(request);
        return http.Response('{}', status);
      }),
    );
    return requests;
  }

  test('without a key nothing goes to our live dashboard', () async {
    expect(await play(_live), isEmpty);
    expect(await play(null), isEmpty); // No address saved: the live one.
  });

  test('with the key, both the clear and the punch carry it', () async {
    await DashboardKey.save(_live, 'test-key');
    final requests = await play(_live);
    expect(requests.map((r) => r.method), ['GET', 'POST']);
    expect(requests.first.url.queryParameters, {'action': 'clear'});
    for (final r in requests) {
      expect(r.headers['X-Dashboard-Key'], 'test-key');
      expect('${r.url}${r.body}', isNot(contains('test-key')));
    }
  });

  test('another server works without a key and never gets ours', () async {
    await DashboardKey.save(_live, 'test-key');
    final requests = await play(_other);
    expect(requests, hasLength(2));
    for (final r in requests) {
      expect(r.headers.keys, isNot(contains('X-Dashboard-Key')));
    }
  });

  test('a refused key is not sent again and again, nor printed', () async {
    await DashboardKey.save(_live, 'test-key');
    final log = <String>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => log.add(message ?? '');
    addTearDown(() => debugPrint = original);
    expect(await play(_live, status: 401), hasLength(2));
    expect(log.join(), isNot(contains('test-key')));
  });

  test('an empty key removes the saved one', () async {
    await DashboardKey.save(_live, 'test-key');
    expect(await DashboardKey.load(' $_live '), 'test-key');
    await DashboardKey.save(_live, '');
    expect(await DashboardKey.load(_live), '');
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });

  test('check: every answer of the server', () async {
    Future<DashboardKeyCheck> check(MockClientHandler handler) =>
        http.runWithClient(
          () => DashboardKey.check(_live, 'k'),
          () => MockClient(handler),
        );
    MockClientHandler answer(String body, [int status = 200]) => (r) async {
      expect('${r.url}', _live.replaceFirst('/data', '/key'));
      expect(r.headers['X-Dashboard-Key'], 'k');
      return http.Response(body, status);
    };
    expect(
      await check(answer('{"required":true,"valid":true}')),
      DashboardKeyCheck.correct,
    );
    expect(
      await check(answer('{"required":true,"valid":false}')),
      DashboardKeyCheck.wrong,
    );
    expect(
      await check(answer('{"required":false,"valid":true}')),
      DashboardKeyCheck.notNeeded,
    );
    expect(await check(answer('', 404)), DashboardKeyCheck.notNeeded);
    expect(await check(answer('', 502)), DashboardKeyCheck.noAnswer);
    expect(await check(answer('<html>')), DashboardKeyCheck.noAnswer);
    expect(
      await check((_) async => throw http.ClientException('no internet')),
      DashboardKeyCheck.noAnswer,
    );
  });
}
