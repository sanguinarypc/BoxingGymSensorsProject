// The Connect screen's list with another Bluetooth device (#27): with the
// Settings switch off it has no button and a tap shows a note; on, it gets
// Connect (Disconnect when connected) like the Boxer devices.
import 'package:box_sensors/widgets/device_list_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const other = 'OtherPhone';
  const note = 'Only Boxer devices can connect (see Settings).';

  Future<List<String>> show(
    WidgetTester tester, {
    required bool allowed,
    bool otherConnected = false,
  }) async {
    final connects = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DeviceListView(
          devices: const ['BlueBoxer', other],
          rssiValues: const {},
          calculateDistance: (_) => 1.0,
          getRSSIColor: (_) => Colors.green,
          onConnect: connects.add,
          connectionNotifiers: {'BlueBoxer': ValueNotifier<bool>(false)},
          isDeviceConnected: (n) => otherConnected && n == other,
          onDisconnect: (_) {},
          otherDevicesAllowed: allowed,
        ),
      ),
    ));
    return connects;
  }

  testWidgets('Switch off: no button for it; a tap shows a note, no connect',
      (tester) async {
    final connects = await show(tester, allowed: false);

    expect(find.text('Connect'), findsOneWidget); // BlueBoxer's only
    await tester.tap(find.text(other));
    await tester.pump();

    expect(find.text(note), findsOneWidget);
    expect(connects, isEmpty);
  });

  testWidgets('Switch on: it gets Connect, and a tap connects it',
      (tester) async {
    final connects = await show(tester, allowed: true);

    expect(find.text('Connect'), findsNWidgets(2));
    await tester.tap(find.text(other));
    await tester.pump();

    expect(connects, [other]);
    expect(find.text(note), findsNothing);
  });

  testWidgets('Switch on and connected: it gets Disconnect', (tester) async {
    await show(tester, allowed: true, otherConnected: true);

    expect(find.text('Disconnect'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget); // BlueBoxer's
  });
}
