// The Connect screen's signal word (#17): smoothed RSSI, three levels with a
// margin, and the old distance in meters kept behind the Settings switch.
import 'package:box_sensors/services/rssi_signal_level.dart';
import 'package:box_sensors/utils/ui_utils.dart';
import 'package:box_sensors/widgets/device_list_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Recorded on the Honor 19/12/2026, one reading every 2 s for a minute, the
// sensors still on the desk (logs in scripts/_logs/rssi17_2026-12-19/).
const blue = {
  '1 m': [-53, -53, -55, -53, -64, -63, -55, -56, -54, -65, -54, -63, -53, -56, -73, -64, -56, -54, -56, -66, -54, -61, -58, -74, -58, -53, -58, -56, -55, -62, -56, -53, -58],
  '1 m, cables moved': [-58, -49, -60, -60, -49, -57, -47, -52, -58, -48, -58, -72, -50, -60, -61, -63, -67, -60, -61, -60, -62, -62, -62, -61, -52, -76, -48, -66, -54, -49, -53, -51, -58],
  '1 m, places swapped': [-63, -52, -47, -50, -80, -45, -51, -57, -46, -79, -54, -47, -57, -50, -82, -45, -49, -49, -51, -46, -52, -55, -45, -51, -47, -50, -67, -58, -47, -55, -46, -48, -46],
  'about 3 m': [-49, -54, -53, -60, -62, -60, -69, -59, -63, -57, -61, -52, -59, -65, -52, -68, -61, -57, -53, -52, -56, -62, -53, -57, -56, -56, -60, -56, -52, -61, -53, -53, -57, -64],
};
const red = {
  '1 m': [-38, -38, -39, -38, -39, -42, -38, -40, -40, -39, -41, -38, -38, -38, -38, -38, -41, -45, -41, -43, -41, -43, -39, -41, -41, -40, -39, -39, -41, -39, -39, -40, -39],
  'about 3 m': [-42, -50, -43, -53, -45, -43, -46, -42, -47, -45, -44, -44, -42, -47, -43, -49, -43, -42, -50, -42, -43, -41, -50, -42, -51, -49, -42, -45, -43, -45, -42, -50, -45, -51],
};

int changes<T>(List<T> shown) =>
    [for (var i = 1; i < shown.length; i++) shown[i] != shown[i - 1]]
        .where((c) => c)
        .length;

void main() {
  late DateTime now;
  RssiSignalLevels levels({int window = 5}) =>
      RssiSignalLevels(window: window, now: () => now);
  setUp(() => now = DateTime(2026, 12, 19, 19));

  // Adds readings 2 s apart, as the Connect screen reads them.
  List<SignalLevel?> replay(RssiSignalLevels s, List<int> readings) => [
    for (final r in readings) ...[
      () {
        now = now.add(const Duration(seconds: 2));
        s.add('d', r);
        return s.level('d');
      }(),
    ],
  ];

  group('Recorded readings', () {
    for (final entry in {...blue.map((k, v) => MapEntry('BlueBoxer $k', v)),
                         ...red.map((k, v) => MapEntry('RedBoxer $k', v))}
        .entries) {
      test('${entry.key}: Strong all the minute, no flicker', () {
        final shown = replay(levels(), entry.value);
        expect(shown.toSet(), {SignalLevel.strong});
      });
    }

    test('BlueBoxer: the old color changed 13-23 times a minute', () {
      for (final readings in blue.values) {
        final old = readings.map(UIUtils.getRSSIColor).toList();
        expect(changes(old), greaterThanOrEqualTo(13));
      }
    });
  });

  test('One stray reading does not move the value', () {
    final s = levels();
    replay(s, [-50, -51, -50, -50, -82]);
    expect(s.value('d'), -50);
    expect(s.level('d'), SignalLevel.strong);
  });

  test('Median of an even count is the rounded middle pair', () {
    final s = levels();
    replay(s, [-50, -55]);
    expect(s.value('d'), -53); // -52.5 rounds away from zero
  });

  test('A level changes only 3 dBm past the border', () {
    final s = levels(window: 1); // no smoothing: the margin alone
    expect(replay(s, [-64, -66, -68, -69, -63, -62, -79, -83, -84, -78, -77]), [
      SignalLevel.strong, // -64
      SignalLevel.strong, // -66: past -65, not 3 past
      SignalLevel.strong, // -68: border -65 minus 3 is still strong
      SignalLevel.good, // -69
      SignalLevel.good, // -63: back over -65, not 3 over
      SignalLevel.strong, // -62
      SignalLevel.good, // -79
      SignalLevel.good, // -83: past -80, not 3 past
      SignalLevel.weak, // -84
      SignalLevel.weak, // -78
      SignalLevel.good, // -77
    ]);
  });

  test('A big drop goes straight to the right level', () {
    final s = levels(window: 1);
    expect(replay(s, [-50, -90]), [SignalLevel.strong, SignalLevel.weak]);
  });

  test('Readings more than 10 s apart start over', () {
    final s = levels();
    replay(s, [-50, -50, -50]);
    now = now.add(const Duration(seconds: 11));
    s.add('d', -85);
    expect(s.value('d'), -85);
    expect(s.level('d'), SignalLevel.weak);
  });

  test('127 (no reading on Android) and 0 are left out', () {
    final s = levels();
    s.add('d', 127);
    s.add('d', 0);
    expect(s.value('d'), isNull);
    expect(s.level('d'), isNull);
  });

  test('Devices are kept apart, and clear forgets them all', () {
    final s = levels();
    s.add('a', -50);
    s.add('b', -85);
    expect(s.level('a'), SignalLevel.strong);
    expect(s.level('b'), SignalLevel.weak);
    s.clear();
    expect(s.level('a'), isNull);
    expect(s.value('b'), isNull);
  });

  test('Settings start on the signal word, not meters', () {
    expect(RssiSignalLevels.showDistanceInMetersByDefault, isFalse);
  });

  group('Connect list', () {
    Future<void> show(WidgetTester tester, RssiSignalLevels? signal) =>
        tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: DeviceListView(
              devices: const ['BlueBoxer', 'RedBoxer'],
              rssiValues: const {'BlueBoxer': -82, 'RedBoxer': -41},
              calculateDistance: (_) => 1.5,
              getRSSIColor: UIUtils.getRSSIColor,
              onConnect: (_) {},
              connectionNotifiers: const {},
              isDeviceConnected: (_) => false,
              onDisconnect: (_) {},
              otherDevicesAllowed: false,
              signalLevels: signal,
            ),
          ),
        ));

    testWidgets('Switch on (no levels): the old RSSI and meters', (t) async {
      await show(t, null);
      expect(find.text('Distance: 1.50 meter(s)'), findsNWidgets(2));
      expect(find.text('-82'), findsOneWidget);
      expect(find.textContaining('Signal:'), findsNothing);
    });

    testWidgets('Switch off: smoothed number and word', (t) async {
      final s = levels();
      for (final r in [-50, -51, -82]) {
        s.add('BlueBoxer', r);
      }
      await show(t, s);
      expect(find.text('Signal: Strong'), findsOneWidget); // BlueBoxer
      expect(find.text('-51'), findsOneWidget); // median, not the -82
      expect(find.text('Signal: –'), findsOneWidget); // RedBoxer: no reading
      expect(find.textContaining('Distance'), findsNothing);
    });
  });
}
