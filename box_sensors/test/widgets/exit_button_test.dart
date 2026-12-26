// "Exit" in the bottom bar and in the side menu: only on Android. iOS gives
// apps no way to close or minimize themselves (Apple QA1561).
import 'package:box_sensors/services/riverpod_imports.dart';
import 'package:box_sensors/widgets/footer.dart';
import 'package:box_sensors/widgets/navbar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('Exit on ${platform.name}', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tapped = <int>[];
      final exit = platform == TargetPlatform.android
          ? findsOneWidget
          : findsNothing;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData(platform: platform),
            home: Scaffold(
              drawer: NavBar(onTabTapped: (_) {}),
              bottomNavigationBar: Footer(
                onTabTapped: tapped.add,
                currentIndex: 0,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Exit'), exit);
      // The other buttons still open their own screen.
      for (final label in ['Connect', 'Games', 'Add Game', 'Settings']) {
        await tester.tap(find.text(label));
      }
      expect(tapped, [0, 1, 2, 3]);

      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      tester.takeException(); // the test font is too wide for the menu
      Finder inMenu(String text) => find.descendant(
        of: find.byType(NavBar),
        matching: find.text(text),
      );
      expect(inMenu('Web Dashboard'), findsOneWidget);
      expect(inMenu('Exit'), exit);
    });
  }
}
