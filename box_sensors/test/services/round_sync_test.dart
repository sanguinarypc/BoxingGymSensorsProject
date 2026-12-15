// What the phone sends to a sensor that comes back during a round (#19):
// settings, then a round start with the round id, time, pause and the next
// punch number, built when it is sent. A fake clock replaces the real one.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:box_sensors/services/round_sync.dart';

String _settings({int roundMinutes = 3}) => jsonEncode({
  'SensorSettings': {
    'FsrSensitivity': '800',
    'FsrThreshold': '200',
    'RoundTime': '${roundMinutes * 60000}',
    'BreakTime': '60000',
  },
});

String _command(int c) => jsonEncode({
  'RoundStatusCommand': {'Command': c},
});

Map<String, dynamic> _join(String message) =>
    (jsonDecode(message) as Map<String, dynamic>)['RoundStatusCommand']
        as Map<String, dynamic>;

void main() {
  var now = 1000000;
  late RoundSync sync;

  setUp(() {
    now = 1000000;
    sync = RoundSync(nowMs: () => now);
  });

  int startRound() {
    final sent = sync.onSend(_command(1));
    return _join(sent)['Id'] as int;
  }

  test('No round started: nothing to join', () {
    sync.onSend(_settings());
    expect(sync.joinSettings(), isNull);
    expect(sync.joinCommand(nextPunch: 1), isNull);
  });

  test('Start gets a 32-bit round id; other messages pass unchanged', () {
    final settings = _settings();
    expect(sync.onSend(settings), settings);
    expect(sync.onSend('not json'), 'not json');
    final id = startRound();
    expect(id, inInclusiveRange(1, 2000000000));
  });

  test('Join: settings first, then the round id, time and next punch', () {
    final settings = _settings();
    sync.onSend(settings);
    final id = startRound();
    now += 47300;

    expect(sync.joinSettings(), settings);
    expect(_join(sync.joinCommand(nextPunch: 15)!), {
      'Command': 1,
      'Id': id,
      'ElapsedMs': 47300,
      'Paused': false,
      'NextPunch': 15,
    });
  });

  test('The join time is the time when it is built, after the settings', () {
    sync.onSend(_settings());
    startRound();
    now += 24000;
    sync.joinSettings();
    now += 1200; // sending the settings takes time (15/12/2026 test: ~1.2 s)
    expect(_join(sync.joinCommand(nextPunch: 1)!)['ElapsedMs'], 25200);
  });

  test('Paused time does not count, and the pause is sent', () {
    sync.onSend(_settings());
    startRound();
    now += 10000;
    sync.onSend(_command(2)); // pause at 10 s
    now += 20000;
    expect(_join(sync.joinCommand(nextPunch: 1)!), containsPair('Paused', true));
    expect(_join(sync.joinCommand(nextPunch: 1)!), containsPair('ElapsedMs', 10000));

    sync.onSend(_command(3)); // resume after 20 s of pause
    now += 5000;
    final join = _join(sync.joinCommand(nextPunch: 1)!);
    expect(join['ElapsedMs'], 15000);
    expect(join['Paused'], false);
  });

  test('In the break, or with under a second left: nothing to join', () {
    sync.onSend(_settings(roundMinutes: 1));
    startRound();
    now += 59500;
    expect(sync.joinSettings(), isNull);
    expect(sync.joinCommand(nextPunch: 1), isNull);
    now += 20000; // in the break
    expect(sync.joinCommand(nextPunch: 1), isNull);
  });

  test('Reset starts a new round with a new id', () {
    sync.onSend(_settings());
    final first = startRound();
    now += 30000;
    final reset = _join(sync.onSend(_command(4)));
    now += 2000;

    expect(reset['Id'], isNot(first));
    final join = _join(sync.joinCommand(nextPunch: 1)!);
    expect(join['Id'], reset['Id']);
    expect(join['ElapsedMs'], 2000);
  });

  test('After End, or when the match ends: nothing to join', () {
    sync.onSend(_settings());
    startRound();
    sync.onSend(_command(5));
    expect(sync.joinCommand(nextPunch: 1), isNull);

    startRound();
    sync.clear();
    expect(sync.joinCommand(nextPunch: 1), isNull);
  });

  test('canJoin: in a running or paused round only', () {
    sync.onSend(_settings(roundMinutes: 1));
    expect(sync.canJoin, isFalse); // no round started
    startRound();
    expect(sync.canJoin, isTrue);
    now += 20000;
    sync.onSend(_command(2)); // paused: still a round to join
    now += 60000;
    expect(sync.canJoin, isTrue);
    sync.onSend(_command(3));
    now += 40000; // the round is over: the break
    expect(sync.canJoin, isFalse);
    startRound();
    sync.onSend(_command(5)); // end
    expect(sync.canJoin, isFalse);
  });

  test('Pause and resume reach a sensor as the round state, phone time (#20)',
      () {
    sync.onSend(_settings());
    final id = startRound();
    now += 7000;
    final pause = _command(2);
    sync.onSend(pause); // pause at 7 s
    var state = _join(sync.stateCommand(pause, nextPunch: 6)!);
    expect(state, {
      'Command': 1,
      'Id': id,
      'ElapsedMs': 7000,
      'Paused': true,
      'NextPunch': 6,
    });

    now += 4000; // 4 s of pause do not count
    final resume = _command(3);
    sync.onSend(resume);
    state = _join(sync.stateCommand(resume, nextPunch: 6)!);
    expect(state['ElapsedMs'], 7000);
    expect(state['Paused'], false);

    // Other messages go as they are.
    expect(sync.stateCommand(_settings(), nextPunch: 1), isNull);
    expect(sync.stateCommand(_command(1), nextPunch: 1), isNull);
    expect(sync.stateCommand(_command(5), nextPunch: 1), isNull);
  });

  test('Many pauses: the sensor gets the phone time each time, nothing adds up',
      () {
    sync.onSend(_settings());
    startRound();
    for (var k = 1; k <= 6; k++) {
      now += 3000; // 3 s of round
      sync.onSend(_command(2));
      expect(
        _join(sync.stateCommand(_command(2), nextPunch: 1)!)['ElapsedMs'],
        3000 * k,
      );
      now += 2000; // 2 s of pause
      sync.onSend(_command(3));
      expect(
        _join(sync.stateCommand(_command(3), nextPunch: 1)!)['ElapsedMs'],
        3000 * k,
      );
    }
    // Under a second left of the 3-minute round: the plain command goes.
    now += 180000 - 18000 - 500;
    sync.onSend(_command(2));
    expect(sync.stateCommand(_command(2), nextPunch: 1), isNull);
  });

  test('Without settings, only the round start is sent', () {
    startRound();
    now += 1000;
    expect(sync.joinSettings(), isNull);
    expect(_join(sync.joinCommand(nextPunch: 1)!)['ElapsedMs'], 1000);
  });

  test('Right after Start, each sensor gets the phone time on its "Started" (#25)',
      () {
    sync.onSend(_settings());
    final id = startRound();

    // As in the test of 15/12 21:46: the Start reached Blue 0.26 s and Red
    // 0.69 s after the phone sent it. Each "Started" brings the phone time
    // then, so both sensors end up on the phone's clock.
    for (final (late, device) in [(260, 'Blue'), (690, 'Red')]) {
      now = 1000000 + late;
      expect(_join(sync.joinCommand(nextPunch: 1)!), {
        'Command': 1,
        'Id': id,
        'ElapsedMs': late,
        'Paused': false,
        'NextPunch': 1,
      }, reason: device);
    }
  });
}
