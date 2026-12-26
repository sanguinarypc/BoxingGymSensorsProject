// The "Android Battery Optimizations" card: only on Android, iOS has no such
// setting (26/12/2026).
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/services/database_helper.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/widgets/android_battery_setting_card.dart';
import 'package:box_sensors/widgets/card_wdgets.dart';
import 'package:box_sensors/widgets/settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeDb implements DatabaseHelper {
  @override
  Future<Map<String, dynamic>?> fetchSettings() async => null;

  @override
  Future<List<Map<String, dynamic>>> fetchWebServers() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBluetooth extends BluetoothManager {
  @override
  // ignore: must_call_super
  void dispose() {}
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('Settings on ${platform.name}: battery card', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseHelperProvider.overrideWithValue(FakeDb()),
            bluetoothManagerProvider.overrideWith((ref) => FakeBluetooth()),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: platform),
            home: SettingsScreen(onTabChange: (_) {}),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(find.byType(ImportDatabaseCard), findsOneWidget);
      expect(
        find.byType(AndroidBatterySettingCard),
        platform == TargetPlatform.android ? findsOneWidget : findsNothing,
      );
    });
  }
}
