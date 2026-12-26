// The strip under the devices bar on the iPhone (home indicator area) has the
// bar's color in every theme; nothing moves, and Android stays as it was.
import 'package:box_sensors/screens/connect_home_screen.dart';
import 'package:box_sensors/services/bluetooth_manager.dart';
import 'package:box_sensors/services/providers.dart';
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/widgets/adaptive_safe_bottom.dart';
import 'package:box_sensors/widgets/status_bar_indicator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const inset = 34.0;

Finder get strip => find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is AdaptiveSafeBottom && w.minBottom == 0,
      ),
      matching: find.byWidgetPredicate(
        (w) => w is Positioned && w.height == inset,
      ),
    );

void main() {
  Future<void> pumpHome(
    WidgetTester tester,
    TargetPlatform platform,
    Color seed,
    Brightness brightness,
  ) async {
    SharedPreferences.setMockInitialValues({});
    // Large on purpose: the test font is wider than the real one.
    tester.view.physicalSize = const Size(3000, 6000);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(bottom: inset * 3);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bluetoothManagerProvider.overrideWith((ref) => BluetoothManager()),
        ],
        child: MaterialApp(
          theme: ThemeData(
            platform: platform,
            colorScheme:
                ColorScheme.fromSeed(seedColor: seed, brightness: brightness),
          ),
          home: const ConnectHomeScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  for (final (seed, brightness) in [
    (Colors.deepPurple, Brightness.light),
    (Colors.red, Brightness.light),
    (Colors.green, Brightness.dark),
  ]) {
    testWidgets('iPhone: the strip has the bar color ($seed, $brightness)',
        (tester) async {
      await pumpHome(tester, TargetPlatform.iOS, seed, brightness);
      final bar = tester.getRect(find.byType(StatusBarIndicator));
      final box = tester.widget<ColoredBox>(
        find.descendant(of: strip, matching: find.byType(ColoredBox)),
      );
      final barColor = tester
          .widget<Material>(
            find
                .descendant(
                  of: find.byType(StatusBarIndicator),
                  matching: find.byType(Material),
                )
                .first,
          )
          .color;
      expect(box.color, barColor);
      expect(tester.getRect(strip.first).top, bar.bottom);
      expect(tester.getRect(strip.first).bottom, 6000 / 3);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('Android: no painted strip, the bar at the same place',
      (tester) async {
    await pumpHome(
        tester, TargetPlatform.android, Colors.deepPurple, Brightness.light);
    expect(strip, findsNothing);
    expect(tester.getRect(find.byType(StatusBarIndicator)).bottom,
        6000 / 3 - inset);
    await tester.pumpWidget(const SizedBox());
  });
}
