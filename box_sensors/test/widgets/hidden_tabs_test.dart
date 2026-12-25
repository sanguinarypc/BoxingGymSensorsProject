// Hidden tabs do not listen to Bluetooth (Ε1, Ε3, 17/12/2026). The four tabs
// sit in an IndexedStack, where a hidden tab is still built and laid out, so
// each Bluetooth update rebuilt the Connect tab and the BoxerServer card under
// a running match: ~65 ms of each ~131 ms frame on the Honor (debug build).
import 'package:box_sensors/screens_widgets/connect_home_screen_widgets.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/widgets/boxer_server_setting_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('A hidden tab is not rebuilt by Bluetooth updates; a shown one is',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final manager = BluetoothManager();
    final tab = ValueNotifier<int>(0); // 0 stands in for the match tab
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bluetoothManagerProvider.overrideWith((ref) => manager)],
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<int>(
              valueListenable: tab,
              builder: (_, index, _) => IndexedStack(
                index: index,
                children: const [
                  SizedBox(),
                  ConnectHomeScreenWidgets(
                    deviceOptions: ['BlueBoxer', 'RedBoxer', 'BoxerServer'],
                  ),
                  SingleChildScrollView(child: BoxerServerSettingCard()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    var round = 0;
    // Sends one Bluetooth-manager update and tells which tabs it marks for
    // a rebuild.
    (bool, bool) update() {
      manager.setCurrentRoundNumber(++round);
      bool dirty(Type t) =>
          tester.element(find.byType(t, skipOffstage: false)).dirty;
      return (dirty(ConnectHomeScreenWidgets), dirty(BoxerServerSettingCard));
    }

    expect(update(), (false, false), reason: 'match tab shown: both hidden');
    await tester.pump();

    tab.value = 1; // Connect shown
    await tester.pump();
    expect(update(), (true, false));
    await tester.pump();

    tab.value = 2; // Settings shown
    await tester.pump();
    expect(update(), (false, true));
    await tester.pump();

    await tester.pumpWidget(const SizedBox()); // stops the Connect tab timer
  });
}
